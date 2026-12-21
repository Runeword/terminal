package main

import (
	"strconv"
	"strings"
)

// runWindows is tmux-tools windows <step>: the steps of the windows
// (tools/windows.conf) that tmux alone doesn't take.
//
//	windows pick   pick a window of any session in fzf, in a popup
//	               (@windows-pick)
//	windows shift <session> <client> <window> <last> <dir>
//	               open a window after the current one in a session full
//	               already (@windows-new, M-t)
//
// They were scripts/windows.sh, which was tmux.sh's __tmux_switch_window, and
// scripts/new-window-shift.sh.
func runWindows(args []string) {
	t := execTmux{}
	switch arg(args, 0) {
	case "pick":
		pickWindow(t)
	case "shift":
		shiftWindows(t, arg(args, 1), arg(args, 2), arg(args, 3), arg(args, 4) == "1", arg(args, 5))
	}
}

// pickWindow lists every window of every session but stacks in fzf, the
// client's under the cursor. The client goes to each window the cursor goes
// to, in another session too, and stays where Enter or Escape leaves it.
func pickWindow(t runner) {
	current, _ := t.run([]string{"display-message", "-p", "#{window_id}"})
	ids, _ := t.run(windowsBut("#{window_id}"))
	// A row is "<session><window> <window id> <session id>": three fields,
	// read from the end ({-1}, {-2}) because a window name can hold spaces.
	// The list shows all but the last two, the ids.
	rows, _ := t.run(windowsBut("#{session_name}#{window_name} #{window_id} #{session_id}"))
	fzf(rows,
		"--with-nth=..-3",
		"--reverse",
		"--cycle",
		"--height", "50%",
		"--delimiter= ",
		"--prompt=  ",
		"--no-separator",
		"--info=inline:",
		"--bind=tab:down,btab:up",
		"--bind=focus:execute-silent(tmux switch-client -t {-1}; tmux select-window -t {-2})",
		"--bind=load:pos("+position(ids, strings.TrimSpace(current))+")",
	)
}

// windowsBut lists every window of every session but stacks.
func windowsBut(format string) []string {
	return []string{"list-windows", "-a", "-f", "#{!=:#{session_name},stacks}", "-F", format}
}

// shiftWindows is M-t once the current session has @wmax windows. The window
// still opens after the current one, and the windows after it shift one place
// right: the session's last window moves to a new session next to it,
// numbered after it, and the sessions after it, in the order of their numbers
// as the status bar shows them, move one number up. A session with no number
// puts the new session after the last, as sessions new numbers them. When the
// current window is the session's last, the new window is the one that moves,
// and the client follows it. Either way it starts in the current pane's
// directory, as M-t's own windows do.
//
// M-t passes its session's id, the client that pressed it (a job's own tmux
// calls would otherwise fall back to the most recently active session), its
// window, whether that window is the session's last, and the pane's
// directory, with any # doubled: new-window expands -c as a format. It was
// scripts/new-window-shift.sh.
func shiftWindows(t runner, current, client, window string, last bool, dir string) {
	out, err := t.run([]string{"list-sessions", "-F", "#{session_id} #{session_name}"})
	if err != nil {
		return
	}
	var sessions []session
	for _, line := range strings.Split(out, "\n") {
		if f := strings.Fields(line); len(f) == 2 {
			sessions = append(sessions, session{id: f[0], name: f[1]})
		}
	}
	fresh, renames := shiftPlan(sessions, current)
	// One tmux call for every step, so no client draws the sessions halfway.
	var b batch
	for _, r := range renames {
		b.add("rename-session", "-t", r.id, r.name)
	}
	// A session starts with a window: the moved window replaces a stand-in.
	b.add("new-window", "-a", "-t", window, "-c", dir)
	b.add("new-session", "-d", "-s", fresh, "sleep", "1")
	b.add("move-window", "-k", "-s", current+":{end}", "-t", "="+fresh+":{start}")
	if last {
		b.add("switch-client", "-c", client, "-t", "="+fresh+":{start}")
	}
	_, _ = t.run(b)
}

// shiftPlan is the number the new session takes, the one after the current
// session's or after the last, and the sessions that move one number up to
// free it, highest first, so that the number each takes is free. Sessions
// without a number stay as they are.
func shiftPlan(sessions []session, current string) (string, []session) {
	byNumber := map[int]string{}
	end, at := 0, 0
	for _, s := range sessions {
		if !numbered(s.name) {
			continue
		}
		n := number(s.name)
		byNumber[n] = s.id
		end = max(end, n)
		if s.id == current {
			at = n + 1
		}
	}
	if at == 0 {
		at = end + 1
	}
	n := at
	for {
		if _, taken := byNumber[n]; !taken {
			break
		}
		n++
	}
	var renames []session
	for n--; n >= at; n-- {
		renames = append(renames, session{id: byNumber[n], name: strconv.Itoa(n + 1)})
	}
	return strconv.Itoa(at), renames
}
