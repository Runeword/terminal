// Command tmux-tools does for the tmux tools (sources/.config/tmux/tools)
// what tmux alone doesn't: a subcommand for each tool, and under it the step
// to take, which tmux runs from a key, a hook or a popup.
//
//	tmux-tools stack <step> ...   the stacked panes' steps and headers
//	                              (tools/stacks.conf)
//	tmux-tools sessions <step> ...
//	                              the numbered sessions' renumbering, a new
//	                              session, the session picker
//	                              (tools/sessions.conf)
//	tmux-tools windows <step> ... the window picker, and M-t in a full
//	                              session (tools/windows.conf)
//	tmux-tools search [<step>] ...
//	                              the search through every pane's text, the
//	                              picker or its steps (tools/search.conf)
//	tmux-tools copy <step> ...    a copy without the indentation its lines
//	                              share on screen, and the link under the
//	                              copy-mode cursor, in the browser
//	                              (tools/copy.conf)
//	tmux-tools glow <step> ...    the plans of the glow under the current
//	                              window, which tmux draws: a sweep at once
//	                              on a switch, and pulses now and then
//	                              (tools/status.conf)
//
// tmux-tools <tool> <step> is its only name. Called as tmux-stack, the name
// it had while it did only the stacks' steps, it is tmux-tools stack: this
// build keeps that name for claude.bash alone (default.nix).
//
// Its subcommands print nothing but what they are for, and a step exits 0
// whatever it did: run-shell shows output or a non-zero exit over the pane.
package main

import (
	"fmt"
	"os"
	"path/filepath"
)

const usage = `usage: tmux-tools stack <step> ...
       tmux-tools sessions renumber [<closed>] | new | pick
       tmux-tools windows pick | shift <session> <client> <window> <last> <dir>
       tmux-tools search [list | preview <pane> <row> <rows> | jump <pane> [<line>]]
       tmux-tools copy dedent [<corners> [<client>]] | open-url <pane> <client>
       tmux-tools glow plan [<session>] | kick <session> | now`

func main() {
	// The program's own path, which a stack's header runs its steps from and
	// the search's picker its preview.
	exe := "tmux-tools"
	if path, err := os.Executable(); err == nil {
		exe = resolved(path)
	}
	args := os.Args[1:]
	if filepath.Base(os.Args[0]) == "tmux-stack" {
		runStack(exe, args)
		return
	}
	if len(args) == 0 {
		fmt.Fprintln(os.Stderr, usage)
		os.Exit(2)
	}
	switch args[0] {
	case "stack":
		runStack(exe, args[1:])
	case "sessions":
		runSessions(args[1:])
	case "windows":
		runWindows(args[1:])
	case "search":
		runSearch(exe, args[1:])
	case "copy":
		os.Exit(runCopy(args[1:], os.Stdin))
	case "glow":
		runGlow(args[1:])
	default:
		fmt.Fprintln(os.Stderr, usage)
		os.Exit(2)
	}
}

// resolved is the path with its symlinks followed: the program's file
// itself, whatever name started it. On macOS, os.Executable gives the path
// the program was started by as it was given, so tmux-stack, as claude.bash
// runs it, would start a stack's header as tmux-stack stack header, which
// takes stack for the step, finds no such step and ends, leaving the stack
// without its header. Linux gives the file itself already. A path that
// doesn't resolve stays as it is.
func resolved(path string) string {
	if file, err := filepath.EvalSymlinks(path); err == nil {
		return file
	}
	return path
}
