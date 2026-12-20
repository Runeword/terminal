package main

import (
	"crypto/sha256"
	"encoding/hex"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"unicode"
	"unicode/utf8"
)

// maxLabel caps a session's label, a short sentence, in characters: the
// status line shows it between the session numbers and the window list, cut
// further to the room a client leaves it (tools/status.conf's @label_room). The prompt
// asks for 48, and models sometimes overshoot by a word or two, which this
// keeps.
const maxLabel = 60

// maxName caps a window's name: the window list holds one per window, and a
// short name is quicker to read. The prompt asks for 16, and models sometimes
// overshoot by a word ("nixos-kernel-upgrade"), which this keeps.
const maxName = 20

// maxPromptPanes bounds the pane lines sent to the model.
const maxPromptPanes = 40

// systemPrompt is the model's system message for a session's label, a
// sentence on the pane lines prompt writes. With it, Qwen3.5 2B gave 25 of 26
// sample sessions a fitting sentence, a few in loose words ("Building logs in
// ci" for a build log open in less), and the other a poor one ("Setting up
// terminal session in claude-sandbox" for a title on sentence labels). Told
// the folders are names, it read terminal as a thing less often, and told ~ is
// home, it stopped writing "in project" for it; told to name each folder once,
// it did worse. An example's words that could fit a session got copied
// ("notes" for a session with none), so these name projects of their own
// (measured 2026-12-06).
const systemPrompt = `You describe tmux sessions. Each input line is one pane: window number, the folder it is in (a project's name, ~ for home), its git branch ("-" for none or the main one), and the title of what runs in it, if any.

Answer with one short sentence on what the session's windows and panes are about, taken together: 4 to 8 plain English words, at most 48 characters, no period at the end. Say what is worked on, from the titles and the branches, and in which project, from the folders. Answer with the sentence only.

Example input:
1 website -
2 website - "Dark mode toggle"
Example answer: Adding a dark mode toggle to website

Example input:
1 api fix/token-refresh
2 api fix/token-refresh
Example answer: Fixing the token refresh of api

Example input:
1 docs - "Release notes for 2.4"
2 ~ -
3 dotfiles feat/tmux-keys
Example answer: Release notes and tmux keys in dotfiles`

// pane is one tmux pane, reduced to what describes the work in it.
type pane struct {
	windowID string // window_id, which groups the panes of a window
	window   string // window index, shown to the model only
	program  string // pane_current_command
	folder   string // the directory's base name, "~" for $HOME
	branch   string // the directory's git branch, "" outside a repository
	title    string // the title the program set, "" when it says nothing
}

// shells are the programs a pane runs when nothing else runs in it.
var shells = []string{"zsh", "bash", "sh", "fish", "dash"}

func isShell(program string) bool {
	return slices.Contains(shells, program)
}

// parsePanes reads list-panes output in paneFormat. branchOf gives a
// directory's git branch.
func parsePanes(out, home, host string, branchOf func(dir string) string) []pane {
	var panes []pane
	for _, line := range strings.Split(strings.TrimRight(out, "\n"), "\n") {
		// The title comes last, so a tab in it stays in it.
		f := strings.SplitN(line, "\t", 5)
		if len(f) != 5 {
			continue
		}
		panes = append(panes, pane{
			windowID: f[0],
			window:   f[1],
			program:  f[2],
			folder:   folderName(f[3], home),
			branch:   branchOf(f[3]),
			title:    cleanTitle(f[4], f[2], host),
		})
	}
	return panes
}

func folderName(dir, home string) string {
	switch dir {
	case "":
		return "-"
	case home:
		return "~"
	}
	return filepath.Base(dir)
}

// cleanTitle keeps what a pane's title says about its work. Claude Code
// prefixes its topic with ✳, or a ◐/◑ spinner that turns every second while it
// works; a pane that never set a title keeps tmux's default, the host name; and
// a shell's title only repeats its folder or last command.
func cleanTitle(title, program, host string) string {
	if isShell(program) {
		return ""
	}
	title = strings.TrimSpace(strings.TrimLeftFunc(title, func(r rune) bool {
		return !unicode.IsLetter(r) && !unicode.IsDigit(r)
	}))
	if title == host || title == "Claude Code" {
		return ""
	}
	title = strings.Map(func(r rune) rune {
		if r == '"' {
			return '\''
		}
		if unicode.IsControl(r) {
			return ' '
		}
		return r
	}, title)
	if r := []rune(title); len(r) > 60 {
		title = string(r[:60])
	}
	return title
}

// describe is a pane's line for a window's name, and for the fingerprint.
func (p pane) describe() string {
	branch := p.branch
	if branch == "" {
		branch = "-"
	}
	line := p.program + " " + p.folder + " " + branch
	if p.title != "" {
		line += ` "` + p.title + `"`
	}
	return line
}

// labelLine is a pane's line for a session's label, but for its window
// number: its folder, branch and title. It leaves out the program, which names
// no work: told so, the model still put zsh, nvim or cargo in its sentences
// ("Fixing glob-perf in cargo with nvim"). A branch that names no work, main
// or master, shows as none: the model took main for a project ("Fixing API
// rate limit for main project").
func (p pane) labelLine() string {
	branch := p.branch
	if branch == "" || slices.Contains(defaultBranches, branch) {
		branch = "-"
	}
	line := p.folder + " " + branch
	if p.title != "" {
		line += ` "` + p.title + `"`
	}
	return line
}

// fingerprint identifies what the panes say to a label or a window's name:
// the lines line makes of them (labelLine or describe), sorted and
// deduplicated, so reordering windows or opening a second shell beside the
// first changes nothing. A label's leaves programs out as its prompt does: a
// program starting asks the model nothing new.
func fingerprint(panes []pane, line func(pane) string) string {
	lines := make([]string, 0, len(panes))
	for _, p := range panes {
		lines = append(lines, line(p))
	}
	slices.Sort(lines)
	sum := sha256.Sum256([]byte(strings.Join(slices.Compact(lines), "\n")))
	return hex.EncodeToString(sum[:8])
}

// maxFolderName caps a folder's name in plainLabel, so that one folder always
// fits in a label with the words around it.
const maxFolderName = 30

// plainLabel describes a session whose panes say nothing but their programs
// and folders (plain: no title, no branch but main or master) by its folders,
// with no need to ask the model, which only guessed at such a session ("No
// active sessions in the current folder"). It names them in the order of the
// windows, ~ as home, and counts them when their names don't fit in a label.
// ok is false when tmux gave no pane a path.
func plainLabel(panes []pane) (label string, ok bool) {
	var folders []string
	for _, p := range panes {
		f := p.folder
		switch {
		case f == "~":
			f = "home"
		case f == "/":
			f = "root"
		case !hasWord(f):
			continue // "-": tmux gave the pane no path
		}
		if r := []rune(f); len(r) > maxFolderName {
			f = string(r[:maxFolderName-1]) + "…"
		}
		if !slices.Contains(folders, f) {
			folders = append(folders, f)
		}
	}
	switch n := len(folders); n {
	case 0:
		return "", false
	case 1:
		// Alone, a folder such as terminal reads as a thing.
		label = "Working in the " + folders[0] + " folder"
	default:
		label = "Working in " + strings.Join(folders[:n-1], ", ") + " and " + folders[n-1]
		if utf8.RuneCountInString(label) > maxLabel {
			label = "Working in " + strconv.Itoa(n) + " folders"
		}
	}
	return cleanLabel(label), true
}

// labelGrammar is the GBNF grammar llama.cpp holds a session's label to: a
// sentence of 3 to 8 words of ASCII letters, digits and ' . / -, opening on a
// capital, a comma allowed after any word but the first, so a small model
// can't wander off the format. The prompt asks for 8 words at most: allowed
// 10, the model wrote "Reviewing sandbox pins and running seccomp filter tests
// in", which maxLabel cut there.
const labelGrammar = `root ::= [A-Z] [a-zA-Z0-9'./-]* (" " [a-zA-Z0-9] [a-zA-Z0-9'./-]* ","?){2,7}`

// labelTokens bounds the tokens of a label: the grammar ends it at 8 words,
// but not a word that goes on.
const labelTokens = 32

// nameGrammar is the GBNF grammar llama.cpp holds a window's name to: 1 to 3
// words of [a-z0-9] joined by hyphens.
const nameGrammar = `root ::= [a-z0-9]+ ("-" [a-z0-9]+)? ("-" [a-z0-9]+)?`

// nameTokens bounds the tokens of a window's name.
const nameTokens = 12

// prompt is the model's input for a session's label: a line per pane, its
// window number and labelLine, each line once.
func prompt(panes []pane) string {
	var lines []string
	for _, p := range panes {
		if len(lines) == maxPromptPanes {
			break
		}
		if line := p.window + " " + p.labelLine(); !slices.Contains(lines, line) {
			lines = append(lines, line)
		}
	}
	return strings.Join(lines, "\n") + "\n"
}

// chatPrompt wraps the system message and the pane lines in Qwen's ChatML
// turns, ending on the empty think block its chat template writes when
// thinking is off. Any program can set a pane title, so "<|" is broken up in
// the lines: no title can close the user turn and open one of its own.
func chatPrompt(system, lines string) string {
	lines = strings.ReplaceAll(strings.TrimSpace(lines), "<|", "< |")
	return promptPrefix(system) + lines + "<|im_end|>\n" +
		"<|im_start|>assistant\n<think>\n\n</think>\n\n"
}

// promptPrefix is what every chatPrompt with this system message starts with,
// up to the pane lines: what the prompt cache holds.
func promptPrefix(system string) string {
	return "<|im_start|>system\n" + system + "<|im_end|>\n<|im_start|>user\n"
}

// answer is the label part of llama-completion's output, which ends with
// "[end of text]" when the model stops by itself.
func answer(out string) string {
	return strings.TrimSpace(strings.TrimSuffix(strings.TrimSpace(out), "[end of text]"))
}

// sanitize turns text into a window's name: the first line, lowercased, its
// runs of anything but a-z and 0-9 turned into one hyphen, at most 3 words and
// maxName characters, cut at a hyphen. Only [a-z0-9-] is left, so no tmux
// style (#[...]) or format (#{...}) can reach the status line.
func sanitize(s string) string {
	line, _, _ := strings.Cut(strings.TrimSpace(s), "\n")
	name := ""
	for i, w := range words(line) {
		if i == 3 {
			break
		}
		next := w
		if name != "" {
			next = name + "-" + w
		}
		if len(next) > maxName {
			if name == "" {
				name = w[:maxName]
			}
			break
		}
		name = next
	}
	return name
}

// cleanLabel turns text into a session's label, the model's or one typed with
// M-N: the first line, each run of spaces made one, at most maxLabel
// characters, cut between two words, with no period, comma, colon, hyphen or
// … to end on (a … is the bar's: it ends a label it cut). It keeps the rest as
// it is, capitals included, but # and ;, and what doesn't print: a # would
// open a tmux style (#[...]) or format (#{...}) in the status line, and a ;
// that ends an argument ends a tmux command. Text without a letter or a digit
// makes no label.
func cleanLabel(s string) string {
	line, _, _ := strings.Cut(strings.TrimSpace(s), "\n")
	line = strings.Map(func(r rune) rune {
		switch {
		case unicode.IsSpace(r):
			return ' '
		case r == '#' || r == ';' || !unicode.IsPrint(r):
			return -1
		}
		return r
	}, line)
	label := ""
	for _, w := range strings.Fields(line) {
		next := w
		if label != "" {
			next = label + " " + w
		}
		if utf8.RuneCountInString(next) > maxLabel {
			if label == "" {
				label = string([]rune(w)[:maxLabel])
			}
			break
		}
		label = next
	}
	label = strings.TrimRightFunc(label, endsNoSentence)
	if !hasWord(label) {
		return ""
	}
	return label
}

// endsNoSentence reports whether a sentence can't end on r.
func endsNoSentence(r rune) bool {
	return strings.ContainsRune(" .,:-…", r)
}

// danglingWords are words no sentence ends on.
var danglingWords = []string{"a", "an", "and", "at", "by", "for", "from", "in", "into", "of", "on", "or", "the", "to", "with"}

// trimDangling takes the words no sentence ends on off the end of the model's
// label, where the grammar's last word or maxLabel can leave one ("...
// seccomp filter tests in"). It leaves the first word.
func trimDangling(label string) string {
	for {
		i := strings.LastIndexByte(label, ' ')
		if i < 0 || !slices.Contains(danglingWords, strings.ToLower(label[i+1:])) {
			return label
		}
		label = strings.TrimRightFunc(label[:i], endsNoSentence)
	}
}

// hasWord reports whether s holds a letter or a digit.
func hasWord(s string) bool {
	return strings.ContainsFunc(s, func(r rune) bool {
		return unicode.IsLetter(r) || unicode.IsDigit(r)
	})
}

// gitBranch returns dir's branch the way claude-statusline does: by reading
// HEAD rather than running git. It is the short commit id when HEAD is
// detached, or "" outside a repository.
func gitBranch(dir string) string {
	gitDir := findGitDir(dir)
	if gitDir == "" {
		return ""
	}
	b, err := os.ReadFile(filepath.Join(gitDir, "HEAD"))
	if err != nil {
		return ""
	}
	head := strings.TrimSpace(string(b))
	if ref, ok := strings.CutPrefix(head, "ref: "); ok {
		branch := strings.TrimPrefix(ref, "refs/heads/")
		// A reftable repository keeps HEAD in its tables and leaves this
		// placeholder in the file.
		if branch == ".invalid" {
			return ""
		}
		return branch
	}
	// Detached: HEAD holds the commit's object id, 40 hex digits (64 in a
	// SHA-256 repository).
	if (len(head) == 40 || len(head) == 64) && strings.Trim(head, "0123456789abcdef") == "" {
		return head[:7]
	}
	return ""
}

// findGitDir walks up from dir to the nearest .git and returns the git
// directory it stands for: .git itself, or in a linked worktree or a
// submodule, the directory the .git file names. "" outside a repository.
func findGitDir(dir string) string {
	if dir == "" {
		return ""
	}
	for {
		dotGit := filepath.Join(dir, ".git")
		if fi, err := os.Stat(dotGit); err == nil {
			if fi.IsDir() {
				return dotGit
			}
			return readGitFile(dotGit)
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			return ""
		}
		dir = parent
	}
}

// readGitFile returns the directory a .git file names on its "gitdir: <path>"
// line, a relative path being relative to the file's directory, or "" when the
// file isn't one.
func readGitFile(path string) string {
	b, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	target, ok := strings.CutPrefix(strings.TrimSpace(string(b)), "gitdir: ")
	if !ok {
		return ""
	}
	if !filepath.IsAbs(target) {
		target = filepath.Join(filepath.Dir(path), target)
	}
	return target
}
