package main

import (
	"os"
)

// runStack does a step of the stacked panes (tools/stacks.conf), tmux-tools
// stack, or draws a header. A stack is a column's panes, one open in the window
// and the others folded away into windows of a session of their own, stacks; a
// header pane above the open one lists the stack's titles. The steps:
//
//	stack toggle <pane> <client>   stack the pane's column, or unstack its
//	                               stack (Alt+Shift+Z)
//	stack below <pane> [<dir> [<command>]]
//	                               open a pane under the pane, into its stack
//	                               or into a new one (M-h)
//	stack add <pane> [<dir> [<command>]]
//	                               open a pane into the pane's stack
//	stack sync <header>            bring a stack in line with its panes
//	stack release <header> <open>  give a header's folded panes back
//	stack header                   draw the stack of the pane it runs in
//
// It was sources/.config/tmux/scripts/stack.sh and stack-header.sh, which it
// replaced function for function, and whose reasons for each step its
// comments keep. Its tests replay the tmux calls those scripts made
// (testdata), and the tmux wrapper's smoke test runs it against real tmux
// servers. exe is this program, which a header runs its sync and release
// from, so that a stack's steps and its header are one build.
//
// It always exits 0 and prints nothing: run-shell shows output or a non-zero
// exit over the pane.
func runStack(exe string, args []string) {
	if len(args) == 0 {
		return
	}
	if args[0] == "header" {
		runHeader(exe, os.Getenv("TMUX_PANE"), os.Stdout)
		return
	}
	s := &stepper{
		tmux:     execTmux{},
		lockPath: lockPath(os.Getenv("TMUX"), os.Getenv("TMUX_TMPDIR"), os.Getuid()),
		header:   headerCommand(exe),
	}
	s.step(args[0], args[1:])
}

// headerCommand is what a new header pane runs: this program's header, by the
// path it runs from, so that a stack's steps and its header are one build.
func headerCommand(exe string) string {
	return "exec '" + exe + "' stack header"
}
