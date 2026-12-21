package main

import (
	"os"
	"slices"
	"sort"
	"strconv"
	"strings"
)

// active names the window's active pane in a P loop: a header split off in a
// call is the window's active pane until the call selects the open one.
const active = "#{P:#{?pane_active,#{pane_id},}}"

// stepper does a step, one process each. A stack is a column's panes, one open
// in the window and the others folded away. tmux keeps every pane of a window
// on screen, at least a line high, so a folded pane leaves the window: it
// waits in a window of the stacks session, which the bar and the session keys
// leave out, and swap-pane brings it back in the open pane's place, which
// tools/stacks.conf does alone (@stack_go: Ctrl+Tab, a click on a title, M-w).
// A header pane above the open one lists the stack's titles (runHeader). It
// holds the stack in its pane options:
//
//	@stack_members  the stack's panes in their order, the open one among them
//	@stack_open     the one open in the window, right under the header
//	@stack_working  1 while a folded pane is a working Claude, which the
//	                window list marks (@claude_working)
//
// Each member names its header in @stack_head. A step fires the event of the
// header whose stack it changed, @stack<header> (set-hook -E), which that
// header waits for to draw again (wait-for -E); tmux's hooks wake the headers
// that a layout or focus change touches (tools/stacks.conf).
type stepper struct {
	tmux     runner
	lockPath string   // empty: no lock (the tests)
	header   string   // the command a new header pane runs
	locked   bool     // the step took the lock, or gave up on it
	held     *os.File // the lock's file, held open until the process exits
}

// step runs the step name with its arguments. Every step but a header's sync
// takes the lock first; sync takes it only to change its stack.
func (s *stepper) step(name string, args []string) {
	arg := func(i int) string {
		if i < len(args) {
			return args[i]
		}
		return ""
	}
	if name != "sync" {
		s.lock()
	}
	switch name {
	case "toggle":
		s.toggle(arg(0), arg(1))
	case "below":
		s.below(arg(0), arg(1), arg(2))
	case "add":
		s.add(s.look(arg(0)), arg(0), arg(1), arg(2))
	case "sync":
		s.sync(arg(0))
	case "release":
		s.release(arg(0), arg(1))
	}
}

func (s *stepper) lock() {
	s.locked = true
	if s.lockPath != "" {
		s.held, _ = lock(s.lockPath, lockTimeout)
	}
}

// do runs a call whose failure the step goes on past, as stack.sh's did: what
// it leaves, the header's next sync puts right.
func (s *stepper) do(args ...string) {
	_, _ = s.tmux.run(args)
}

// out runs a call and returns what it printed, its last newline cut, or
// nothing when it failed.
func (s *stepper) out(args ...string) string {
	o, err := s.tmux.run(args)
	if err != nil {
		return ""
	}
	return strings.TrimSuffix(o, "\n")
}

func (s *stepper) look(pane string) look {
	o, _ := s.tmux.run(lookArgs(pane))
	return parseLook(o)
}

// opt is a pane option, empty when unset or when the pane is gone.
func (s *stepper) opt(pane, name string) string {
	return s.out("show", "-pqv", "-t", pane, name)
}

// alive says whether a pane is in a session: one whose window is going still
// answers, with none.
func (s *stepper) alive(pane string) bool {
	return s.out("display", "-p", "-t", pane, "#{session_name}") != ""
}

func (s *stepper) folded(pane string) bool {
	return s.out("display", "-p", "-t", pane, "#{session_name}") == "stacks"
}

// unfold brings a folded pane back under the header, in the room the open
// pane left, which the header took when the open pane closed; or, when the
// pane beside it in a row took that room, in room the header takes first.
func (s *stepper) unfold(pane, head string) {
	if _, err := s.tmux.run([]string{"join-pane", "-d", "-v", "-s", pane, "-t", head}); err != nil {
		s.do("resize-pane", "-t", head, "-y", "8", ";", "join-pane", "-d", "-v", "-s", pane, "-t", head)
	}
}

// freshArgs is the call that makes a new pane, folded: a window opened in the
// session right after its window index, as a pane split off there would be, in
// dir (the session's directory without it) and with that session's
// environment, and moved to the stacks session in the same call, so that no
// client shows it there; with cmd, it runs that command there. The session is
// renumbered once the window has left (move-window -r), which takes the
// windows after the index back to their numbers: opening the window moved
// them one up, and tmux skips renumber-windows for a move-window given -s,
// which would leave the number the window had empty. Without the stacks
// session up, it starts the session around a stand-in window, closed once the
// pane is in: a session can't start without a window.
func freshArgs(session, index, dir, cmd string, stacksUp bool) []string {
	next, _ := strconv.Atoi(index)
	var b batch
	if !stacksUp {
		b.add("new-session", "-d", "-s", "stacks", "-n", "hold", "sleep 60")
	}
	nw := []string{"new-window", "-d", "-a", "-t", session + ":" + index, "-P", "-F", "#{pane_id}"}
	if dir != "" {
		nw = append(nw, "-c", dir)
	}
	if cmd != "" {
		nw = append(nw, cmd)
	}
	b.add(nw...)
	b.add("move-window", "-d", "-s", session+":"+strconv.Itoa(next+1), "-t", "=stacks:")
	b.add("move-window", "-r", "-t", session)
	if !stacksUp {
		b.add("kill-window", "-t", "=stacks:hold")
	}
	return b
}

// fresh makes a new pane, folded (freshArgs), and returns its id. The window
// stays in the session if the move failed, as it does once the stacks session
// closed since the look; it is killed then.
func (s *stepper) fresh(l look, dir, cmd string) (string, bool) {
	o, err := s.tmux.run(freshArgs(l.session, l.index, dir, cmd, l.stacksUp))
	pane := strings.TrimSpace(o)
	if err != nil {
		if pane != "" {
			s.do("kill-pane", "-t", pane)
		}
		return "", false
	}
	return pane, true
}

// borders unsets pane-border-indicators in window unless a header other than
// head is left in it, and pane-border-status, which stacks set before their
// titles moved into the header.
func (s *stepper) borders(window, head string) {
	for _, line := range strings.Split(s.out("list-panes", "-t", window, "-F", "#{pane_id} #{@stack_members}"), "\n") {
		if f := strings.Fields(line); len(f) > 1 && f[0] != head {
			return
		}
	}
	s.do("set", "-wu", "-t", window, "pane-border-indicators", ";", "set", "-wu", "-t", window, "pane-border-status")
}

// column is the pane's column at the look: the panes of its window as wide as
// it that start where it does, from the top, but floating panes and those
// already in a stack.
func column(l look) []string {
	var col []row
	for _, r := range l.rows {
		if r.window == l.window && r.left == l.left && r.width == l.width &&
			r.floating == "0" && r.head == "" && r.members == "" {
			col = append(col, r)
		}
	}
	sort.SliceStable(col, func(i, j int) bool { return col[i].top < col[j].top })
	ids := make([]string, len(col))
	for i, r := range col {
		ids[i] = r.id
	}
	return ids
}

// stack stacks the pane's column, the pane open; a pane alone in its column
// stacks with a new pane below, the one open. With below (M-h), the pane gets
// a new pane under it instead when its column holds others, side by side, or
// when it floats. Either new pane opens in dir and runs cmd, each when given.
func (s *stepper) stack(l look, pane, client string, below bool, dir, cmd string) {
	if l.window == "" {
		return
	}
	if l.floating && !below {
		args := []string{"display-message"}
		if client != "" {
			args = append(args, "-c", client)
		}
		s.do(append(args, "A floating pane doesn't stack")...)
		return
	}
	// Zoomed, the pane spans the window, and no pane would share its column:
	// the column is read once the window is unzoomed.
	if l.zoomed {
		s.do("resize-pane", "-Z", "-t", pane)
		l = s.look(pane)
	}
	members := column(l)
	switch {
	case len(members) == 1 && members[0] == pane:
		s.lone(l, pane, dir, cmd)
	case below:
		// A column Alt+Shift+Z unstacked, or a floating pane, which is in
		// none: the pane below splits off, 8 lines high.
		args := []string{"split-window", "-v", "-l", "8", "-t", pane}
		if dir != "" {
			args = append(args, "-c", dir)
		}
		if cmd != "" {
			args = append(args, cmd)
		}
		s.do(args...)
	default:
		s.do(stackArgs(l, pane, members, s.header)...)
	}
}

// lone makes a stack of a pane alone in its column and a new pane below it,
// the one open. The new pane opens folded (fresh) and comes in in the pane's
// place as the pane folds, in the call that splits the header off above the
// pane, so that the window goes from the pane to the stack at once. A call
// that fails takes the new pane back.
func (s *stepper) lone(l look, pane, dir, cmd string) {
	fresh, ok := s.fresh(l, dir, cmd)
	if !ok {
		return
	}
	if _, err := s.tmux.run(loneArgs(l, pane, fresh, s.header)); err != nil {
		s.do("kill-pane", "-t", fresh)
	}
}

// loneArgs is lone's call: the new pane's window first made the size the pane
// has under a header two lines high; the header, split off, the window's
// active pane until the new one is selected, and so what the window's id names
// for a pane option, and what the P loop finds for its id. The header, started
// in that call, first reads the stack once the call is done, and so needs no
// event.
func loneArgs(l look, pane, fresh, header string) []string {
	var b batch
	b.add("resize-window", "-t", fresh, "-x", l.width, "-y", strconv.Itoa(l.height-3))
	b.add("split-window", "-v", "-b", "-l", "2", "-t", pane, header)
	b.add("set", "-p", "-t", l.window, "@stack_members", pane+" "+fresh)
	b.add("set", "-p", "-t", l.window, "@stack_open", fresh)
	b.add("set", "-w", "-t", l.window, "pane-border-indicators", "off")
	b.add("set", "-Fp", "-t", pane, "@stack_head", active)
	b.add("swap-pane", "-d", "-s", fresh, "-t", pane)
	b.add("set", "-Fp", "-t", fresh, "@stack_head", active)
	b.add("select-pane", "-t", fresh)
	return b
}

// stackArgs stacks a column in one call, open open, as lone does: the header
// is the window's active pane until the open pane is selected, and the other
// members fold away into windows of the stacks session, started for them when
// it isn't up.
func stackArgs(l look, open string, members []string, header string) []string {
	var b batch
	b.add("split-window", "-v", "-b", "-l", "1", "-t", open, header)
	b.add("set", "-p", "-t", l.window, "@stack_members", strings.Join(members, " "))
	b.add("set", "-p", "-t", l.window, "@stack_open", open)
	b.add("set", "-w", "-t", l.window, "pane-border-indicators", "off")
	for _, m := range members {
		b.add("set", "-Fp", "-t", m, "@stack_head", active)
	}
	if !l.stacksUp {
		b.add("new-session", "-d", "-s", "stacks", "-n", "hold", "sleep 60")
	}
	for _, m := range members {
		if m != open {
			b.add("break-pane", "-d", "-s", m, "-t", "=stacks:")
		}
	}
	if !l.stacksUp {
		b.add("kill-window", "-t", "=stacks:hold")
	}
	b.add("resize-pane", "-t", l.window, "-y", strconv.Itoa(len(members)))
	b.add("select-pane", "-t", open)
	return b
}

// unstackArgs puts the stack of the header head, as the look read it, back in
// the column in one call: those before the open pane above it, in order, those
// after it under it, from the last. Each comes in a line high, taken from the
// open pane, which would otherwise halve at each; the column is spread out
// evenly after. A member gone at the look is left out, and with the open pane
// gone nothing joins it. The window's border options go with its last header.
func unstackArgs(l look, head string) []string {
	var members []string
	var open, window string
	others := map[string]bool{}
	for _, r := range l.rows {
		if r.id == head {
			members, open, window = strings.Fields(r.members), r.open, r.window
		} else if r.members != "" {
			others[r.window] = true
		}
	}
	var above, below []string
	before := true
	for _, m := range members {
		switch {
		case m == open:
			before = false
		case !l.alive[m]:
		case before:
			above = append(above, m)
		default:
			below = append([]string{m}, below...)
		}
	}
	var b batch
	if l.alive[open] {
		for _, m := range above {
			b.add("join-pane", "-d", "-b", "-v", "-l", "1", "-s", m, "-t", open)
		}
		for _, m := range below {
			b.add("join-pane", "-d", "-v", "-l", "1", "-s", m, "-t", open)
		}
	}
	for _, m := range members {
		if l.alive[m] {
			b.add("set", "-pu", "-t", m, "@stack_head")
		}
	}
	if !others[window] {
		b.add("set", "-wu", "-t", window, "pane-border-indicators")
		b.add("set", "-wu", "-t", window, "pane-border-status")
	}
	b.add("kill-pane", "-t", head)
	b.add("select-layout", "-E", "-t", open)
	b.add("select-pane", "-t", open)
	return b
}

// toggle is Alt+Shift+Z: it unstacks the pane's stack, or the header's, or
// stacks the pane's column. A pane that names a header gone forgets it first,
// and is looked at again.
func (s *stepper) toggle(pane, client string) {
	l := s.look(pane)
	head := l.head
	if l.members != "" {
		head = pane
	}
	if head != "" && l.alive[head] {
		s.do(unstackArgs(l, head)...)
		return
	}
	if head != "" {
		s.do("set", "-pu", "-t", pane, "@stack_head")
		l = s.look(pane)
	}
	s.stack(l, pane, client, false, "", "")
}

// below is M-h. Stacks are the default: in a stack the new pane goes into it
// (add), and from a pane alone in its column it makes a stack of the two
// (stack). The new pane opens in dir, the pane's own from M-h, and runs cmd,
// each when given.
func (s *stepper) below(pane, dir, cmd string) {
	l := s.look(pane)
	head := l.head
	if head != "" && l.alive[head] {
		s.add(l, pane, dir, cmd)
		return
	}
	if head != "" {
		s.do("set", "-pu", "-t", pane, "@stack_head")
		l = s.look(pane)
	}
	s.stack(l, pane, "", true, dir, cmd)
}

// add opens a new pane under the open one, which folds, and puts it after it
// in the stack. It opens folded (fresh) and comes in in the open pane's place
// as Ctrl+Tab opens one, in the call that makes the header a line higher. The
// open pane, its header and the stack's members come from the look; a call
// that fails takes the new pane back.
func (s *stepper) add(l look, open, dir, cmd string) {
	head := l.head
	var stacked []string
	if r, ok := l.row(head); ok {
		stacked = strings.Fields(r.members)
	}
	fresh, ok := s.fresh(l, dir, cmd)
	if !ok {
		return
	}
	if _, err := s.tmux.run(addArgs(l, open, head, fresh, insertAfter(stacked, open, fresh))); err != nil {
		s.do("kill-pane", "-t", fresh)
	}
}

// insertAfter is members with fresh after open, or as they are without open.
func insertAfter(members []string, open, fresh string) []string {
	out := make([]string, 0, len(members)+1)
	for _, m := range members {
		out = append(out, m)
		if m == open {
			out = append(out, fresh)
		}
	}
	return out
}

// addArgs is add's call: the new pane's window first made the size the open
// pane then has, the header's event fired once the stack is changed.
func addArgs(l look, open, head, fresh string, members []string) []string {
	var b batch
	b.add("resize-pane", "-t", head, "-y", strconv.Itoa(len(members)))
	b.add("resize-window", "-t", fresh, "-x", l.width, "-y", strconv.Itoa(l.height-1))
	b.add("swap-pane", "-d", "-s", fresh, "-t", open)
	b.add("set", "-p", "-t", fresh, "@stack_head", head)
	b.add("set", "-p", "-t", head, "@stack_members", strings.Join(members, " "))
	b.add("set", "-p", "-t", head, "@stack_open", fresh)
	b.add("select-pane", "-t", fresh)
	b.add("set-hook", "-E", "@stack"+head)
	return b
}

// dissolve puts the last pane of a stack back in the column, under the
// header, which goes. The header is killed last: sync runs in the header's
// process group, which the kill hangs up, and the lock goes with it.
func (s *stepper) dissolve(head, last string) {
	window := s.out("display", "-p", "-t", head, "#{window_id}")
	if last != "" {
		if s.folded(last) {
			s.unfold(last, head)
		}
		s.do("set", "-pu", "-t", last, "@stack_head", ";", "select-pane", "-t", last)
	}
	s.borders(window, head)
	s.do("kill-pane", "-t", head)
}

// syncPlan is what sync makes of a stack: its members still in a session, in
// their order, and the pane to open in place of an open one gone: the next
// one, or the last before it.
func syncPlan(members []string, open string, alive map[string]bool) (kept []string, next, before string, gone bool) {
	passed := false
	for _, m := range members {
		if alive[m] {
			kept = append(kept, m)
			if passed {
				if next == "" {
					next = m
				}
			} else {
				before = m
			}
		}
		if m == open {
			passed = true
		}
	}
	return kept, next, before, !slices.Contains(kept, open)
}

// sync brings a stack in line with its panes: it forgets the closed ones,
// opens another when the open one closed, unstacks a stack left with one, and
// keeps the header as high as the stack has panes. The header checks the same
// before it runs sync, but a step may have put the stack in line since its
// read: then sync changes nothing and takes no lock. A change is made under
// the lock, from the stack read again, as a step may be changing it.
func (s *stepper) sync(head string) {
	state := fields(s.out("display", "-p", "-t", head, "#{@stack_members}|#{@stack_open}|#{pane_height}|#{window_zoomed_flag}"), 4)
	members, open, height, zoomed := state[0], state[1], state[2], state[3]
	if members == "" {
		return
	}
	alive := map[string]bool{}
	for _, p := range strings.Fields(s.out("list-panes", "-a", "-F", "#{pane_id}")) {
		alive[p] = true
	}
	kept, next, before, gone := syncPlan(strings.Fields(members), open, alive)
	n := strconv.Itoa(len(kept))
	inLine := strings.Join(kept, " ") == members
	if len(kept) >= 2 && !gone && inLine && (zoomed == "1" || height == n) {
		return
	}
	if !s.locked {
		s.lock()
		s.sync(head)
		return
	}
	if len(kept) <= 1 {
		last := ""
		if len(kept) == 1 {
			last = kept[0]
		}
		s.dissolve(head, last)
		return
	}
	if gone {
		open = next
		if open == "" {
			open = before
		}
		s.unfold(open, head)
		s.do("set", "-p", "-t", head, "@stack_open", open, ";", "select-pane", "-t", open)
	}
	if !inLine {
		s.do("set", "-p", "-t", head, "@stack_members", strings.Join(kept, " "))
	}
	f := strings.Fields(s.out("display", "-p", "-t", head, "#{pane_height} #{window_zoomed_flag}"))
	f = append(f, "", "")
	if f[1] != "1" && f[0] != n {
		s.do("resize-pane", "-t", head, "-y", n)
	}
}

// release gives a header's folded panes back as the header ends. The header's
// own options say which pane is open while the header is still there, a header
// that stopped on its own; the open pane its process last saw may have folded
// since. The folded panes come back under the open pane, or under the header,
// in room it takes first, when the open one is gone; else the window is gone,
// and they go with it. None folded: a step took the stack apart (unstack,
// dissolve) and put its panes back itself, and spreading the window out now
// would undo what came since, such as a split of the pane the stack left.
func (s *stepper) release(head, lastOpen string) {
	open := s.opt(head, "@stack_open")
	if open == "" {
		open = lastOpen
	}
	var folded []string
	for _, line := range strings.Split(s.out("list-panes", "-s", "-t", "=stacks", "-F", "#{pane_id} #{@stack_head}"), "\n") {
		if f := strings.Fields(line); len(f) > 1 && f[1] == head {
			folded = append(folded, f[0])
		}
	}
	if len(folded) == 0 {
		return
	}
	anchor := ""
	switch {
	case open != "" && s.alive(open) && !s.folded(open):
		anchor = open
	case s.alive(head):
		anchor = head
	}
	for _, m := range folded {
		switch anchor {
		case "":
			s.do("kill-pane", "-t", m)
		case open:
			s.do("join-pane", "-d", "-v", "-l", "1", "-s", m, "-t", open)
		default:
			s.unfold(m, head)
		}
	}
	if anchor == "" {
		return
	}
	for _, m := range append(append(strings.Fields(s.opt(head, "@stack_members")), folded...), open) {
		if m != "" {
			s.do("set", "-pu", "-t", m, "@stack_head")
		}
	}
	s.do("select-layout", "-E", "-t", anchor)
	s.borders(s.out("display", "-p", "-t", anchor, "#{window_id}"), head)
}
