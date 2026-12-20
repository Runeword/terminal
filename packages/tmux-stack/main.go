// Command tmux-stack does the steps of the stacked panes (tools/stacks.conf)
// and draws their headers. A stack is a column's panes, one open in the window
// and the others folded away into windows of a session of their own, stacks;
// a header pane above the open one lists the stack's titles. The steps:
//
//	tmux-stack toggle <pane> <client>   stack the pane's column, or unstack its
//	                                     stack (Alt+Shift+Z)
//	tmux-stack below <pane> [<dir> [<command>]]
//	                                     open a pane under the pane, into its
//	                                     stack or into a new one (M-h)
//	tmux-stack add <pane> [<dir> [<command>]]
//	                                     open a pane into the pane's stack
//	tmux-stack sync <header>            bring a stack in line with its panes
//	tmux-stack release <header> <open>  give a header's folded panes back
//	tmux-stack header                    draw the stack of the pane it runs in
//
// It is sources/.config/tmux/scripts/stack.sh and stack-header.sh in Go,
// function for function, which run it wherever the tmux server's PATH has it;
// their comments say why each step does what it does. Its tests replay the
// tmux calls those scripts made (testdata), and the tmux wrapper's smoke test
// runs it against real tmux servers.
//
// It always exits 0 and prints nothing: run-shell shows output or a non-zero
// exit over the pane.
package main

import (
	"os"
)

func main() {
	if len(os.Args) < 2 {
		return
	}
	exe, err := os.Executable()
	if err != nil {
		exe = "tmux-stack"
	}
	if os.Args[1] == "header" {
		runHeader(exe, os.Getenv("TMUX_PANE"), os.Stdout)
		return
	}
	s := &stepper{
		tmux:     execTmux{},
		lockPath: lockPath(os.Getenv("TMUX"), os.Getenv("TMUX_TMPDIR"), os.Getuid()),
		header:   headerCommand(exe),
	}
	s.step(os.Args[1], os.Args[2:])
}

// headerCommand is what a new header pane runs: this program's header, by the
// path it runs from, so that a stack's steps and its header are one build.
func headerCommand(exe string) string {
	return "exec '" + exe + "' header"
}
