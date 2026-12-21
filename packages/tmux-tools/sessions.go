package main

import (
	"fmt"
	"os"
	"os/exec"
	"slices"
	"strconv"
	"strings"
)

// runSessions is tmux-tools sessions <step>: the steps of the numbered
// sessions (tools/sessions.conf) that tmux alone doesn't take.
//
//	sessions renumber [<closed>]  close the gaps in the session numbers: the
//	                              session-closed hook runs it with the closed
//	                              session's name, @sessions-renumber without,
//	                              as claude.bash does once it has restored
//	                              Claude's sessions
//	sessions new                  open a session numbered after the last and
//	                              go to it, as M-n does from a session 0 or
//	                              past a gap tmux alone can't fill
//	                              (@sessions-new)
//	sessions pick                 pick a session in fzf, in a popup
//	                              (@sessions-pick)
//
// They were scripts/sessions.sh, and before it tmux.sh's
// __tmux_renumber_sessions, __tmux_new_session and __tmux_switch_session.
func runSessions(args []string) {
	t := execTmux{}
	switch arg(args, 0) {
	case "renumber":
		renumberSessions(t, arg(args, 1))
	case "new":
		newSession(t)
	case "pick":
		pickSession(t)
	}
}

// numbered matches the name of a session the tools number.
func numbered(name string) bool {
	_, ok := digits(name)
	return ok
}

// A session and a client, as renumber reads them.
type (
	session struct{ id, name string }
	client  struct {
		name, on string
		hasLast  bool
	}
)

// renumberSessions compacts numerically-named sessions back to a gap-free 1..N
// -- the session-level analogue of renumber-windows. Wired to the
// session-closed hook (tools/sessions.conf), so killing a middle session (2 of
// 1,2,3) closes the gap (-> 1,2) instead of leaving 1,3, and an attached
// session simply follows its own rename. Non-numeric session names are left
// untouched.
//
// closed is the closed session's name. tmux has moved its clients to the
// session before it by name as text (detach-on-destroy previous), which from
// ten sessions on is not the one before it in the status bar: closing 2 sends
// them to 10. So a client tmux moved goes on to the session before it by
// number, or from the first to the last (renumberPlan).
//
// It also refreshes every client's status line: tmux only flags a redraw for
// clients attached to the session that changed, but status-left lists all
// sessions (#{S:...}) on every bar, so a client on another session would
// otherwise show the killed/renamed sessions until the next status-interval
// tick (windows never lag).
//
// This runs on every session close and its latency is visible, so it is kept
// to two tmux calls: one reads the sessions, the clients and @session_moved,
// and one source-file applies the whole command batch.
func renumberSessions(t runner, closed string) {
	out, err := t.run([]string{
		"list-sessions", "-F", "S #{session_id} #{session_name}", ";",
		"list-clients", "-F", "C #{client_name} #{session_id} #{client_last_session}", ";",
		"display-message", "-p", "M #{@session_moved}",
	})
	if err != nil {
		return
	}
	var sessions []session
	var clients []client
	moved := ""
	for _, line := range strings.Split(out, "\n") {
		f := strings.SplitN(line, " ", 3)
		switch {
		case len(f) == 3 && f[0] == "S":
			sessions = append(sessions, session{id: f[1], name: f[2]})
		case len(f) >= 3 && f[0] == "C":
			c := strings.Fields(line)
			clients = append(clients, client{name: c[1], on: c[2], hasLast: len(c) > 3})
		case len(f) >= 1 && f[0] == "M":
			moved = strings.TrimSpace(strings.TrimPrefix(line, "M"))
		}
	}
	cmd := exec.Command("tmux", "source-file", "-")
	cmd.Stdin = strings.NewReader(strings.Join(renumberPlan(sessions, clients, moved, closed), "\n") + "\n")
	_ = cmd.Run()
}

// renumberPlan is the commands that renumber the sessions after closed went:
// a client tmux moved goes on to the session before closed by number, or from
// the first to the last; the numbered sessions become 1..N in their order; and
// every client's status line is drawn again.
//
// tmux moved a client if it is on the session tmux picked, the one before
// closed by name as text, and has no last session (tmux clears it). A client
// moved by C-M-Enter or M-S-<n> can look the same, when the session it left
// closed; those keys (@session_carry, tools/sessions.conf) name the session
// they close in @session_moved, which this leaves alone. With two such
// clients, one tmux moved can't be told from one already there, so neither
// moves.
//
// Renaming the k-th smallest number to k is collision-free in this order:
// first the numbers that go down, ascending (the k-th smallest is then >= k,
// so its target is free), then those that go up, descending. Only a session 0
// goes up, with those after it up to the gap: plain tmux names its first
// session 0, and 0 1 3 becomes 1 2 3.
func renumberPlan(sessions []session, clients []client, moved, closed string) []string {
	id := map[string]string{}
	var nums []string
	for _, s := range sessions {
		id[s.name] = s.id
		if numbered(s.name) {
			nums = append(nums, s.name)
		}
	}
	slices.SortStableFunc(nums, func(a, b string) int { return number(a) - number(b) })
	var plan []string
	if numbered(closed) && closed != moved && len(nums) > 0 {
		// tmux's pick: the name before closed as text, or the last.
		picked, top := "", ""
		for _, s := range sessions {
			if s.name < closed && (picked == "" || s.name > picked) {
				picked = s.name
			}
			if top == "" || s.name > top {
				top = s.name
			}
		}
		if picked == "" {
			picked = top
		}
		// The bar's: the number before closed, or the last.
		before := nums[len(nums)-1]
		for i := len(nums) - 1; i >= 0; i-- {
			if number(nums[i]) < number(closed) {
				before = nums[i]
				break
			}
		}
		if numbered(picked) && picked != before {
			var moving []string
			for _, c := range clients {
				if c.on == id[picked] && !c.hasLast {
					moving = append(moving, c.name)
				}
			}
			if len(moving) == 1 {
				plan = append(plan, fmt.Sprintf("switch-client -c '%s' -t '%s'", moving[0], id[before]))
			}
		}
	}
	for i, n := range nums {
		if number(n) > i+1 {
			plan = append(plan, fmt.Sprintf("rename-session -t =%s %d", n, i+1))
		}
	}
	for i := len(nums) - 1; i >= 0; i-- {
		if number(nums[i]) < i+1 {
			plan = append(plan, fmt.Sprintf("rename-session -t =%s %d", nums[i], i+1))
		}
	}
	if moved != "" {
		plan = append(plan, "set -gu @session_moved")
	}
	for _, c := range clients {
		plan = append(plan, "refresh-client -S -t "+c.name)
	}
	return plan
}

// number is a numbered session's number.
func number(name string) int {
	n, _ := strconv.Atoi(name)
	return n
}

// newSession opens a session numbered after the last, which the client goes
// to.
func newSession(t runner) {
	out, _ := t.run([]string{"list-sessions", "-F", "#{session_name}"})
	last := 0
	for _, name := range strings.Split(out, "\n") {
		if numbered(name) {
			last = max(last, number(name))
		}
	}
	made, err := t.run([]string{"new-session", "-d", "-s", strconv.Itoa(last + 1), "-P", "-F", "#{session_name}"})
	if err != nil {
		return
	}
	_, _ = t.run([]string{"switch-client", "-t", strings.TrimSpace(made)})
}

// pickSession lists the sessions but stacks in fzf, the client's under the
// cursor: the client goes to each session the cursor goes to, and stays on the
// one Enter picks.
func pickSession(t runner) {
	current, _ := t.run([]string{"display-message", "-p", "#{session_id}"})
	ids, _ := t.run(sessionsBut("#{session_id}"))
	names, _ := t.run(sessionsBut("#{session_name}"))
	picked := fzf(names,
		"--reverse",
		"--cycle",
		"--height", "50%",
		"--no-separator",
		"--prompt=  ",
		"--info=inline:",
		"--bind=tab:down,btab:up",
		"--bind=enter:execute(echo {1})+abort",
		"--bind=focus:execute-silent(tmux switch-client -t {1})",
		"--bind=load:pos("+position(ids, strings.TrimSpace(current))+")",
	)
	if picked == "" {
		return
	}
	_, _ = t.run([]string{"switch-client", "-t", picked})
}

// sessionsBut lists every session but stacks, where the folded panes of a
// stack wait (tools/stacks.conf): no session key lists it, goes to it, or
// moves a window into it.
func sessionsBut(format string) []string {
	return []string{"list-sessions", "-f", "#{!=:#{session_name},stacks}", "-F", format}
}

// position is the line, counted from 1, that holds want alone, or nothing.
func position(lines, want string) string {
	for i, l := range strings.Split(lines, "\n") {
		if l == want {
			return strconv.Itoa(i + 1)
		}
	}
	return ""
}

// fzf runs fzf on rows, on the terminal it draws on, and returns the first
// line it prints.
func fzf(rows string, opts ...string) string {
	cmd := exec.Command("fzf", opts...)
	cmd.Stdin = strings.NewReader(rows)
	cmd.Stderr = os.Stderr
	out, _ := cmd.Output()
	line, _, _ := strings.Cut(string(out), "\n")
	return line
}
