package main

import (
	"fmt"
	"io"
	"os"
	"slices"
	"strconv"
	"strings"
	"unicode/utf8"
)

// runSearch is tmux-tools search [<step>]: Alt+/ (tools/search.conf) runs it
// in a popup, a fuzzy search through the text of every pane, its scrollback
// included, which goes to the line picked. It was scripts/search-panes.sh.
//
//	search                          the picker
//	search list                     its rows, tab-separated: pane, line, row,
//	                                rows, window, text
//	search preview <pane> <row> <rows>
//	search jump <pane> [<line>]     no line: the pane itself
//
// Each row of the list is a line of a pane, after its window as the status bar
// shows it (number and name). The current pane's lines come first, then the
// other panes' by when their window last had output; each pane's newest lines
// first, and each text once, where it was last printed, blank lines left out.
// A line that wrapped on screen is one row, whole: capture-pane -F flags each
// screen row that goes on into the next with a W, and -N -T keep the spaces a
// row ends with where it wrapped. The query matches the lines, not the
// windows.
//
// The preview shows the line in its pane, highlighted, among the lines around
// it. Enter switches to the pane, puts it in copy mode with the line in the
// middle of the screen and the cursor on it, and marks it there
// (copy-mode-mark-style, tmux.conf): jump-to-mark (M-x) comes back to it.
//
// A folded pane of a stack (tools/stacks.conf) is listed under its stack's
// window, and Enter opens it in the stack first, as Ctrl+Tab does (@stack_go).
// The headers, which only list the stack's titles, are left out.
//
// A pane's lines and screen rows are both counted from 0 at the top of its
// history: <line> is the line's place among the lines, <row> its first screen
// row, and <rows> how many rows it takes. The preview goes by rows, which stay
// as they are while the popup is open. The jump goes by the line: a pane that
// changes size as the client comes to it has its lines wrapped again, at other
// rows, but in the same order.
func runSearch(exe string, args []string) {
	t := execTmux{}
	switch arg(args, 0) {
	case "list":
		listLines(t, os.Stdout)
	case "preview":
		row, _ := strconv.Atoi(arg(args, 2))
		rows, _ := strconv.Atoi(arg(args, 3))
		width, err := strconv.Atoi(os.Getenv("FZF_PREVIEW_COLUMNS"))
		if err != nil {
			width = 80
		}
		previewLine(t, os.Stdout, arg(args, 1), row, rows, width)
	case "jump":
		jumpTo(t, arg(args, 1), arg(args, 2))
	default:
		pickLine(t, exe)
	}
}

// previewContext is how many lines of the pane the preview shows above and
// below the line; its window opens centred on the line
// (+<context + 1>-/2).
const previewContext = 100

// pickLine lists the lines in fzf and goes to the one picked.
func pickLine(t runner, exe string) {
	var rows strings.Builder
	listLines(t, &rows)
	picked := fzf(rows.String(),
		"--ansi",
		"--delimiter=\t",
		"--with-nth=5..",
		"--nth=2..",
		"--accept-nth=1,2",
		"--tiebreak=index",
		"--reverse",
		"--cycle",
		"--no-separator",
		"--prompt=  ",
		"--info=inline:",
		"--preview="+shellQuote(exe)+" search preview {1} {3} {4}",
		fmt.Sprintf("--preview-window=down,60%%,border-top,+%d-/2", previewContext+1),
	)
	pane, line, ok := strings.Cut(picked, "\t")
	if !ok || pane == "" {
		return
	}
	jumpTo(t, pane, strings.TrimRight(line, "\t "))
}

// shellQuote quotes s for the shell fzf runs its preview in.
func shellQuote(s string) string {
	return "'" + strings.ReplaceAll(s, "'", `'\''`) + "'"
}

// A pane the search lists, after the window it shows in.
type searched struct {
	pane, window string
	activity     int64
}

// listLines writes the rows of the list.
func listLines(t runner, w io.Writer) {
	current, _ := t.run([]string{"display", "-p", "#{pane_id}"})
	panes, err := t.run([]string{
		"list-panes", "-a", "-F",
		"#{pane_id}\t#{session_name}\t#{session_name}:#{window_index} #{=/20/…:#{?@wlabel,#{@wlabel},#{window_name}}}\t#{window_activity}\t#{@stack_head}\t#{@stack_members}",
	})
	if err != nil {
		return
	}
	for _, p := range searchedPanes(panes, strings.TrimSpace(current)) {
		captured, err := t.run([]string{"capture-pane", "-p", "-F", "-N", "-T", "-S", "-", "-E", "-", "-t", p.pane})
		if err != nil {
			continue
		}
		for _, row := range listRows(p.pane, p.window, captured) {
			_, _ = io.WriteString(w, row+"\n")
		}
	}
}

// searchedPanes is every pane but the headers, after the window it shows in,
// padded to the widest, and sorted: the current pane, then by window activity,
// and panes alike in that by their lines as text. A folded pane, waiting in
// the stacks session, shows in its stack's window.
func searchedPanes(listed, current string) []searched {
	type pane struct{ id, session, window, activity, head, header string }
	var all []pane
	byID := map[string]pane{}
	for _, line := range strings.Split(listed, "\n") {
		f := strings.Split(line, "\t")
		if len(f) != 6 {
			continue
		}
		p := pane{f[0], f[1], f[2], f[3], f[4], f[5]}
		all = append(all, p)
		byID[p.id] = p
	}
	type shown struct {
		pane, window, line string
		activity           int64
	}
	var list []shown
	width := 0
	for _, p := range all {
		if p.header != "" {
			continue
		}
		in := p
		if p.session == "stacks" {
			head, ok := byID[p.head]
			if !ok {
				continue
			}
			in = head
		}
		activity, _ := strconv.ParseInt(in.activity, 10, 64)
		if p.id == current {
			activity = 9999999999
		}
		list = append(list, shown{pane: p.id, window: in.window, activity: activity})
		width = max(width, utf8.RuneCountInString(in.window))
	}
	for i := range list {
		list[i].window += strings.Repeat(" ", width-utf8.RuneCountInString(list[i].window))
		list[i].line = fmt.Sprintf("%d\t%s\t%s", list[i].activity, list[i].pane, list[i].window)
	}
	// sort -k1,1nr: by activity, newest first, then by the whole line.
	slices.SortStableFunc(list, func(a, b shown) int {
		if a.activity != b.activity {
			if a.activity > b.activity {
				return -1
			}
			return 1
		}
		return strings.Compare(a.line, b.line)
	})
	panes := make([]searched, len(list))
	for i, s := range list {
		panes[i] = searched{pane: s.pane, window: s.window, activity: s.activity}
	}
	return panes
}

// A line of a pane: its text, and its first screen row and how many it takes,
// counted from the top of the history.
type paneLine struct {
	text        string
	first, rows int
}

// paneLines joins the screen rows capture-pane -F printed into the pane's
// lines: a row flagged W goes on into the next. Each row starts with its
// flags, then a space.
func paneLines(captured string) []paneLine {
	var lines []paneLine
	open := false
	rows := strings.Split(captured, "\n")
	if strings.HasSuffix(captured, "\n") {
		rows = rows[:len(rows)-1]
	}
	for i, row := range rows {
		flags, text, _ := strings.Cut(row, " ")
		if !open {
			lines = append(lines, paneLine{first: i})
		}
		l := &lines[len(lines)-1]
		l.text += text
		l.rows = i + 1 - l.first
		open = strings.Contains(flags, "W")
	}
	return lines
}

// listRows is a pane's rows of the list: its lines, newest first, each text
// once and none blank, trailing spaces left off.
func listRows(pane, window, captured string) []string {
	lines := paneLines(captured)
	seen := map[string]bool{}
	var rows []string
	for i := len(lines) - 1; i >= 0; i-- {
		text := strings.TrimRight(lines[i].text, " \t")
		if strings.Trim(text, " \t") == "" || seen[text] {
			continue
		}
		seen[text] = true
		rows = append(rows, fmt.Sprintf("%s\t%d\t%d\t%d\t\033[38;2;83;94;115m%s\033[0m\t%s",
			pane, i, lines[i].first, lines[i].rows, window, text))
	}
	return rows
}

// previewLine writes the line's rows among the lines around them, the line's
// own highlighted across the preview's width. capture-pane counts lines from
// the top of the screen, the history's negative: row <r> from the top of the
// history is line <r - history_size>. The line's own rows come again without
// their colours, to highlight.
func previewLine(t runner, w io.Writer, pane string, row, rows, width int) {
	out, err := t.run([]string{"display", "-p", "-t", pane, "#{history_size}"})
	if err != nil {
		return
	}
	hsize, _ := strconv.Atoi(strings.TrimSpace(out))
	from := max(row-previewContext, 0)
	last := row + rows - 1
	captured, err := t.run([]string{
		"capture-pane", "-ep", "-S", strconv.Itoa(from - hsize), "-E", strconv.Itoa(last + previewContext - hsize), "-t", pane, ";",
		"capture-pane", "-p", "-S", strconv.Itoa(row - hsize), "-E", strconv.Itoa(last - hsize), "-t", pane,
	})
	if err != nil {
		return
	}
	for _, l := range previewRows(captured, previewContext-row+from, row-from+1, rows, width) {
		_, _ = io.WriteString(w, l+"\n")
	}
}

// previewRows lays out the preview: pad empty lines, so that the line stays
// in the middle near the history's top, then the lines around it, the line's
// own rows, from at on, replaced by their plain copies, which the capture
// ends with, padded to width and highlighted.
func previewRows(captured string, pad, at, rows, width int) []string {
	l := strings.Split(captured, "\n")
	if strings.HasSuffix(captured, "\n") {
		l = l[:len(l)-1]
	}
	n := len(l) - rows
	out := make([]string, 0, pad+max(n, 0))
	for range pad {
		out = append(out, "")
	}
	for i := 1; i <= n; i++ {
		if i < at || i >= at+rows {
			out = append(out, l[i-1]+"\033[0m")
			continue
		}
		t := l[n+i-at]
		if c := utf8.RuneCountInString(t); c < width {
			t += strings.Repeat(" ", width-c)
		}
		out = append(out, "\033[38;2;255;255;255;48;2;20;41;38m"+t+"\033[0m")
	}
	return out
}

// jumpTo goes to the pane and, with a line, onto it in copy mode.
func jumpTo(t runner, pane, line string) {
	// A folded pane, waiting in the stacks session, opens in its stack first:
	// @stack_go, in its header's window, swaps it in for the open pane.
	head, err := t.run([]string{"display", "-p", "-t", pane, "#{?#{==:#{session_name},stacks},#{@stack_head},}"})
	if err != nil {
		return
	}
	if head = strings.TrimSpace(head); head != "" {
		_, _ = t.run([]string{"set", "-w", "-t", head, "@stack_to", pane, ";", "run-shell", "-C", "-t", head, "#{E:@stack_go}"})
	}
	// -Z: a zoomed window stays zoomed, on the pane.
	if _, err := t.run([]string{"switch-client", "-Z", "-t", pane}); err != nil {
		return
	}
	// No line: the pane itself (the pane search, when its title, names or
	// place matched).
	want, err := strconv.Atoi(line)
	if err != nil {
		return
	}
	// The line's first row as the pane is now, at the client's size.
	captured, err := t.run([]string{"capture-pane", "-p", "-F", "-S", "-", "-E", "-", "-t", pane})
	if err != nil {
		return
	}
	row, ok := lineRow(captured, want)
	if !ok {
		return
	}
	out, err := t.run([]string{"display", "-p", "-t", pane, "#{history_size} #{pane_height}"})
	if err != nil {
		return
	}
	var hsize, height int
	if _, err := fmt.Sscan(out, &hsize, &height); err != nil {
		return
	}
	_, _ = t.run(jumpArgs(pane, row, hsize, height))
}

// lineRow is the first screen row of the pane's line, counted from 0.
func lineRow(captured string, line int) (int, bool) {
	n := 0
	open := false
	rows := strings.Split(captured, "\n")
	if strings.HasSuffix(captured, "\n") {
		rows = rows[:len(rows)-1]
	}
	for i, row := range rows {
		if !open {
			if n == line {
				return i, true
			}
			n++
		}
		flags, _, _ := strings.Cut(row, " ")
		open = strings.Contains(flags, "W")
	}
	return 0, false
}

// jumpArgs puts the pane in copy mode with row in the middle of the screen,
// as near as the history's ends allow, and the cursor on it, marked. The view
// starts at the row top, and goto-line takes how far that is from the bottom;
// the cursor goes from the top down to the row.
func jumpArgs(pane string, row, hsize, height int) []string {
	top := min(max(row-(height-1)/2, 0), hsize)
	down := min(row-top, height-1)
	var b batch
	b.add("copy-mode", "-t", pane)
	b.add("send", "-X", "-t", pane, "goto-line", strconv.Itoa(hsize-top))
	b.add("send", "-X", "-t", pane, "top-line")
	if down > 0 {
		b.add("send", "-X", "-t", pane, "-N", strconv.Itoa(down), "cursor-down")
	}
	b.add("send", "-X", "-t", pane, "set-mark")
	return b
}
