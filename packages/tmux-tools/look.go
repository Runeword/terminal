package main

import (
	"strconv"
	"strings"
)

// lookPane and lookPanes are what Alt+Shift+Z and M-h read, in one tmux call
// (lookArgs): the pane's options and geometry, then every pane of every
// session, a line each, its fields split at |, which no pane id, flag or
// option here holds. Each step read each of these with a call of its own:
// Alt+Shift+Z made 11 tmux calls to stack a column of three, ~51 ms with
// typed keys held back, and 16 to unstack it, ~78 ms, about 5 ms a call.
const (
	lookPane  = "S|#{@stack_head}|#{@stack_members}|#{pane_left}|#{pane_width}|#{pane_height}|#{pane_floating_flag}|#{window_zoomed_flag}|#{window_id}|#{session_id}|#{window_index}"
	lookPanes = "P|#{pane_id}|#{==:#{session_name},stacks}|#{window_id}|#{pane_top}|#{pane_left}|#{pane_width}|#{pane_floating_flag}|#{@stack_head}|#{@stack_members}|#{@stack_open}"
)

func lookArgs(pane string) []string {
	return []string{"display", "-p", "-t", pane, lookPane, ";", "list-panes", "-a", "-F", lookPanes}
}

// row is a pane at a look: its id, whether it waits in the stacks session,
// its window, top, left and width, whether it floats, and its @stack_head,
// @stack_members and @stack_open.
type row struct {
	id                  string
	parked              bool
	window              string
	top                 int
	left, width         string
	floating            string
	head, members, open string
}

// look is what a step read of a pane: its own options and geometry, and a row
// for every pane of every session. window is empty when the pane was gone.
type look struct {
	head, members          string
	left, width            string
	height                 int
	floating, zoomed       bool
	window, session, index string
	rows                   []row
	alive                  map[string]bool // the panes in a session
	stacksUp               bool            // the stacks session is up
}

func parseLook(out string) look {
	l := look{alive: map[string]bool{}}
	for _, line := range strings.Split(out, "\n") {
		kind, rest, _ := strings.Cut(line, "|")
		switch kind {
		case "S":
			f := fields(rest, 10)
			l.head, l.members, l.left, l.width = f[0], f[1], f[2], f[3]
			l.height, _ = strconv.Atoi(f[4])
			l.floating, l.zoomed = f[5] == "1", f[6] == "1"
			l.window, l.session, l.index = f[7], f[8], f[9]
		case "P":
			f := fields(rest, 10)
			top, _ := strconv.Atoi(f[3])
			r := row{
				id: f[0], parked: f[1] == "1", window: f[2], top: top,
				left: f[4], width: f[5], floating: f[6],
				head: f[7], members: f[8], open: f[9],
			}
			l.rows = append(l.rows, r)
			l.alive[r.id] = true
			if r.parked {
				l.stacksUp = true
			}
		}
	}
	return l
}

// fields splits s at | into n fields, the last taking the rest, and makes up
// the ones it lacks with empty ones, as the shell's read did.
func fields(s string, n int) []string {
	f := strings.SplitN(s, "|", n)
	for len(f) < n {
		f = append(f, "")
	}
	return f
}

// row returns the look's row for pane, and whether it has one.
func (l look) row(pane string) (row, bool) {
	for _, r := range l.rows {
		if r.id == pane {
			return r, true
		}
	}
	return row{}, false
}
