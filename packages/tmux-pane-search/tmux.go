package main

import (
	"bytes"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
)

// tmuxClient runs tmux against one server: the -S socket given, or the one
// $TMUX names. Always with -u: tmux takes a client outside tmux with no
// UTF-8 locale for one that can't show UTF-8, and gives it _ for each control
// character in what it prints, the fields' separators included, and for
// every character past ASCII in a pane's lines.
type tmuxClient struct {
	socket string
}

func (t tmuxClient) run(args ...string) ([]byte, error) {
	if t.socket != "" {
		args = append([]string{"-S", t.socket}, args...)
	}
	cmd := exec.Command("tmux", append([]string{"-u"}, args...)...)
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	out, err := cmd.Output()
	if err != nil {
		return nil, fmt.Errorf("tmux %s: %w: %s", args[0], err, strings.TrimSpace(stderr.String()))
	}
	return out, nil
}

// paneInfo is what list-panes says of a pane.
type paneInfo struct {
	id, session, window, windowName string
	windowLabel, sessionLabel       string
	title, path, command            string
	outputGen, historyGen           string
	activity                        time.Time
	head                            string // @stack_head: a folded pane's header
	header                          bool   // @stack_members: a stack's header
}

// The fields of a pane, \x1f apart: no title or name holds one.
var paneFields = []string{
	"#{pane_id}", "#{session_name}", "#{window_index}", "#{window_name}",
	"#{@wlabel}", "#{@label}", "#{pane_title}", "#{pane_current_path}",
	"#{pane_current_command}", "#{pane_output_generation}",
	"#{history_generation}", "#{window_activity}", "#{@stack_head}",
	"#{@stack_members}", "#{host}",
}

func (t tmuxClient) panes() ([]paneInfo, error) {
	out, err := t.run("list-panes", "-a", "-F", strings.Join(paneFields, "\x1f"))
	if err != nil {
		return nil, err
	}
	var infos []paneInfo
	for _, line := range strings.Split(strings.TrimRight(string(out), "\n"), "\n") {
		f := strings.Split(line, "\x1f")
		if len(f) != len(paneFields) {
			continue
		}
		secs, _ := strconv.ParseInt(f[11], 10, 64)
		// A pane that never set a title has tmux's, the host name, which
		// says nothing of it (tools/stacks.conf's @stack_title_format skips it too).
		if f[6] == f[14] {
			f[6] = ""
		}
		infos = append(infos, paneInfo{
			id: f[0], session: f[1], window: f[2], windowName: f[3],
			windowLabel: f[4], sessionLabel: f[5], title: f[6], path: f[7],
			command: f[8], outputGen: f[9], historyGen: f[10],
			activity: time.Unix(secs, 0), head: f[12], header: f[13] != "",
		})
	}
	return infos, nil
}

// capture gives a pane's last n lines and its screen, wrapped lines joined
// back into the lines they were (-J), trailing spaces cut. n < 0 gives its
// whole history.
func (t tmuxClient) capture(pane string, n int) ([]string, error) {
	start := "-"
	if n >= 0 {
		start = strconv.Itoa(-n)
	}
	out, err := t.run("capture-pane", "-p", "-J", "-S", start, "-E", "-", "-t", pane)
	if err != nil {
		return nil, err
	}
	lines := strings.Split(strings.TrimSuffix(string(out), "\n"), "\n")
	for i, l := range lines {
		lines[i] = strings.TrimRight(l, " ")
	}
	return lines, nil
}

// branches finds the git branch of a folder, from the HEAD of the repository
// it is in, read rather than asked of git, and kept for a while: the search
// asks for every pane's folder each time a pane changes.
type branches struct {
	mu   sync.Mutex
	seen map[string]branchSeen
}

type branchSeen struct {
	branch string
	at     time.Time
}

const branchTTL = 10 * time.Second

func (b *branches) of(dir string, now time.Time) string {
	b.mu.Lock()
	defer b.mu.Unlock()
	if s, ok := b.seen[dir]; ok && now.Sub(s.at) < branchTTL {
		return s.branch
	}
	if b.seen == nil {
		b.seen = map[string]branchSeen{}
	}
	branch := gitBranch(dir)
	b.seen[dir] = branchSeen{branch, now}
	return branch
}

// gitBranch reads the branch HEAD names in the repository dir is in: .git is
// a folder, or a file naming one (a worktree's). A detached HEAD gives its
// commit's first 8 digits.
func gitBranch(dir string) string {
	for d := dir; d != "" && d != "/" && d != "."; d = filepath.Dir(d) {
		gitPath := filepath.Join(d, ".git")
		fi, err := os.Stat(gitPath)
		if err != nil {
			continue
		}
		if !fi.IsDir() {
			data, err := os.ReadFile(gitPath)
			if err != nil {
				return ""
			}
			target, ok := strings.CutPrefix(strings.TrimSpace(string(data)), "gitdir: ")
			if !ok {
				return ""
			}
			if !filepath.IsAbs(target) {
				target = filepath.Join(d, target)
			}
			gitPath = target
		}
		data, err := os.ReadFile(filepath.Join(gitPath, "HEAD"))
		if err != nil {
			return ""
		}
		head := strings.TrimSpace(string(data))
		if ref, ok := strings.CutPrefix(head, "ref: refs/heads/"); ok {
			return ref
		}
		if len(head) >= 8 {
			return head[:8]
		}
		return head
	}
	return ""
}
