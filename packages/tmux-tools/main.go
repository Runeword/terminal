// Command tmux-tools does for the tmux tools (sources/.config/tmux/tools)
// what tmux alone doesn't: a subcommand for each tool, which tmux runs from a
// key, a hook or a popup.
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
//	tmux-tools copy-dedent [<corners> [<client>]]
//	                              a copy without the indentation its lines
//	                              share on screen (tools/copy.conf)
//	tmux-tools open-url <pane> <client>
//	                              the link under the copy-mode cursor, in the
//	                              browser (tools/copy.conf)
//
// Called as tmux-stack, the name it had while it did only the stacks' steps,
// and which claude.bash runs, it is tmux-tools stack.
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
       tmux-tools copy-dedent [<corners> [<client>]]
       tmux-tools open-url <pane> <client>`

func main() {
	// The program's own path, which a stack's header runs its steps from.
	exe, err := os.Executable()
	if err != nil {
		exe = "tmux-tools"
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
	case "copy-dedent":
		os.Exit(runCopyDedent(args[1:], os.Stdin))
	case "open-url":
		runOpenURL(args[1:])
	default:
		fmt.Fprintln(os.Stderr, usage)
		os.Exit(2)
	}
}
