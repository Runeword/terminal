package main

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"os/exec"
	"os/signal"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"syscall"
)

// headerSelf and headerPanes are what a header reads: its stack, its height,
// whether its window is zoomed, @stack_working and its session's colour, then
// every pane's id, focus, working Claude and title (@stack_title_format).
const (
	headerSelf  = "#{@stack_members}|#{@stack_open}|#{pane_height}|#{window_zoomed_flag}|#{@stack_working}|#{@color}"
	headerPanes = "#{pane_id}|#{pane_active}|#{?#{E:@claude_working_pane},1,}|#{E:@stack_title_format}"
)

// The colours a header draws in: the window list's grey, white for the open
// pane's title while it has the focus, and the bar's grey for the * of a
// session past the eight colours, which has none.
const (
	textColour  = "\033[38;2;122;124;158m"
	whiteColour = "\033[38;2;255;255;255m"
	noColour    = "#7a7c9e"
)

var hexColour = regexp.MustCompile(`^#[0-9a-fA-F]{6}$`)

// headerArgs is a header's call: it reads the stack, then waits for the
// header's event, @stack<its pane id>, which tmux's hooks and the steps fire
// for a change to its stack. tmux runs a call's commands in one go, with no
// hook between them, so a change after the read fires the event for a wait
// that has started; tmux keeps no event that no one waits for, so a wait
// started once the header had drawn would miss a change that came while it
// drew. The line "." ends the read.
func headerArgs(self string) []string {
	return []string{
		"display", "-p", "-t", self, headerSelf, ";",
		"list-panes", "-a", "-F", headerPanes, ";",
		"display", "-p", ".", ";",
		"wait-for", "-E", "@stack" + self,
	}
}

// headerRead is what a header's call read before its wait.
type headerRead struct {
	members, open, height, zoomed, was, colour string
	panes                                      []headerPane
}

type headerPane struct {
	id, active, busy, title string
}

// readHeader reads a header's call up to the line "." that ends the read. It
// returns false without one: the call failed, as it does once the pane is gone.
func readHeader(r *bufio.Reader) (headerRead, bool) {
	var h headerRead
	first := true
	for {
		line, err := r.ReadString('\n')
		line = strings.TrimSuffix(line, "\n")
		switch {
		case err != nil && line == "":
			return h, false
		case first:
			f := fields(line, 6)
			h.members, h.open, h.height, h.zoomed, h.was, h.colour = f[0], f[1], f[2], f[3], f[4], f[5]
			first = false
		case line == ".":
			return h, true
		default:
			f := fields(line, 4)
			h.panes = append(h.panes, headerPane{id: f[0], active: f[1], busy: f[2], title: f[3]})
		}
		if err != nil {
			return h, false
		}
	}
}

// drawn is a header's draw: the frame it prints, busy ("1" while a folded pane
// is a working Claude, which the window list marks through @stack_working,
// read as was), the open pane, whether the stack is out of line with its
// panes, and the stack's state, which says whether a sync changed it.
type drawn struct {
	frame, busy, was, open string
	unsynced               bool
	state                  string
}

// render draws the stack's titles, one per line, round the stack: the open
// pane's on the middle line, the lower of the two middle ones with an even
// count, the previous pane's right above it and the next pane's right under
// it, the others going on round the stack from those. An open pane missing
// from the stack leaves them all in their order, the first at the top. Each
// title starts with its pane's place in the stack from 1 and is drawn in the
// window list's grey, the open pane's white while it has the focus; a working
// Claude's gets a * in the session's colour, steady where the bar's breathes:
// a header draws only when its event comes, and frames of its own couldn't
// keep step with the bar's, which tmux times on a clock a header can't read.
// Each line is erased first, from
// its start, so that a shorter title leaves nothing of the one it replaces;
// the lines a longer list left under these go too.
func render(h headerRead) drawn {
	alive := map[string]bool{}
	active, busy, title := map[string]string{}, map[string]string{}, map[string]string{}
	for _, p := range h.panes {
		alive[p.id] = true
		active[p.id], busy[p.id], title[p.id] = p.active, p.busy, p.title
	}
	colour := h.colour
	if !hexColour.MatchString(colour) {
		colour = noColour
	}
	star := "\033[38;2;" + rgb(colour) + "m"
	m := strings.Fields(h.members)
	n := len(m)
	// Out of line: a member closed, the open one among them, a stack down to
	// one pane, or a header not as high as its stack has panes, the check
	// sync starts with.
	var kept []string
	here := false
	for _, id := range m {
		if alive[id] {
			kept = append(kept, id)
			if id == h.open {
				here = true
			}
		}
	}
	height, heightErr := strconv.Atoi(h.height)
	inLine := len(kept) >= 2 && here && strings.Join(kept, " ") == h.members &&
		(h.zoomed == "1" || (heightErr == nil && height == len(kept)))
	d := drawn{
		was:      h.was,
		open:     h.open,
		unsynced: h.members != "" && !inLine,
		state:    h.members + "|" + h.open + "|" + h.height + "|" + h.zoomed,
	}
	k := slices.Index(m, h.open)
	mid := 0
	if k >= 0 {
		mid = n/2 + 1
	}
	var b strings.Builder
	for i := 1; i <= n; i++ {
		j := i
		if mid > 0 {
			j = ((k+i-mid)%n+n)%n + 1
		}
		p := m[j-1]
		c := textColour
		if i == mid && active[h.open] == "1" {
			c = whiteColour
		}
		fmt.Fprintf(&b, "\033[%d;1H\033[2K%s %d%s", i, c, j, titled(title[p], busy[p] == "1", star))
		if i != mid && busy[p] == "1" {
			d.busy = "1"
		}
	}
	if heightErr == nil && n < height {
		fmt.Fprintf(&b, "\033[%d;1H\033[J", n+1)
	}
	d.frame = b.String()
	return d
}

// titled is a pane's title, with a * after it while its Claude works.
func titled(title string, busy bool, star string) string {
	if !busy {
		return title
	}
	return strings.TrimSuffix(title, " ") + star + "* "
}

// rgb is #rrggbb as r;g;b.
func rgb(colour string) string {
	v, _ := strconv.ParseUint(colour[1:], 16, 32)
	return fmt.Sprintf("%d;%d;%d", v>>16&0xff, v>>8&0xff, v&0xff)
}

// runHeader draws the stack of the header pane self until the pane goes. A
// stack out of line goes to a sync first, which brings it in line, and may end
// it, and this pane with it: the wait is given up for it, since what sync
// changes need not fire an event, and the stack is read again at once; and
// again only if it changed since that sync began, so that a stack sync leaves
// as it is gets drawn all the same. As the header ends, on a hangup or a
// signal or once its pane is gone, its folded panes go to release, which gives
// them back to the window, or closes them with it.
func runHeader(exe, self string, w io.Writer) {
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGHUP, syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	open := ""
	defer func() {
		_ = exec.Command(exe, "stack", "release", self, open).Run()
	}()
	// No cursor, and a line too long for the pane is cut at its edge.
	_, _ = io.WriteString(w, "\033[?25l\033[?7l")
	synced := ""
	for ctx.Err() == nil {
		// The wait has no timeout; a signal ends it.
		cmd := exec.CommandContext(ctx, "tmux", headerArgs(self)...)
		pipe, err := cmd.StdoutPipe()
		if err != nil {
			return
		}
		if err := cmd.Start(); err != nil {
			return
		}
		h, ok := readHeader(bufio.NewReader(pipe))
		if !ok {
			_ = cmd.Wait()
			return
		}
		d := render(h)
		open = d.open
		if d.unsynced && d.state != synced {
			_ = cmd.Process.Kill()
			_ = cmd.Wait()
			synced = d.state
			_ = exec.Command(exe, "stack", "sync", self).Run()
			continue
		}
		synced = ""
		_, _ = io.WriteString(w, d.frame)
		if d.busy != d.was {
			_, _ = execTmux{}.run([]string{"set", "-p", "-t", self, "@stack_working", d.busy})
		}
		_, _ = io.Copy(io.Discard, pipe)
		if err := cmd.Wait(); err != nil {
			return
		}
	}
}
