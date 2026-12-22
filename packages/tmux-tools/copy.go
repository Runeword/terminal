package main

import (
	"io"
	"os/exec"
	"strings"
)

// runCopy is tmux-tools copy <step>, copy mode's copies and links
// (tools/copy.conf):
//
//	copy dedent [<corners> [<client>]]   a copy without the indentation its
//	                                     lines share on screen
//	copy open-url <pane> <client>        the link under the cursor, in the
//	                                     browser (url.go)
//
// It returns the exit code: dedent's 1 when nothing was copied, which its
// binding reports, and 0 otherwise. An unknown step does nothing, as the
// other tools' do.
func runCopy(args []string, in io.Reader) int {
	switch arg(args, 0) {
	case "dedent":
		return runCopyDedent(args[1:], in)
	case "open-url":
		runOpenURL(args[1:])
	}
	return 0
}

// runCopyDedent is tmux-tools copy dedent [<corners> [<client>]]: copy mode's
// copies pipe what they copy through it (tools/copy.conf). It drops the
// indentation every non-blank line shares on screen, such as the two columns
// Claude Code draws its replies in, and keeps the rest, so a block pastes as
// it reads. corners holds the selection's #{selection_start_x},
// #{selection_start_y}, #{selection_end_x}, #{selection_end_y} and
// #{rectangle_toggle}: a selection that starts past the indentation, where
// back-to-indentation leaves the cursor, copies a first line without it, and
// its top corner says where that line starts. A rectangle's lines all start at
// its left edge, and a copy without corners (copy-command) counts from column
// 0. The result becomes a paste buffer, and -w hands it to the clipboard of
// the client named, or of the one tmux picks. A failure says so on that client
// rather than leave nothing copied without a word. It was
// scripts/copy-dedent.sh.
func runCopyDedent(args []string, in io.Reader) int {
	corners, client := arg(args, 0), arg(args, 1)
	// A format tmux left as it was names no client.
	if strings.HasPrefix(client, "#{") {
		client = ""
	}
	text, err := io.ReadAll(in)
	if err != nil {
		return copyFailed(client, "the copy couldn't be read")
	}
	load := []string{"load-buffer", "-w"}
	if client != "" {
		load = append(load, "-t", client)
	}
	cmd := exec.Command("tmux", append(load, "-")...)
	cmd.Stdin = strings.NewReader(dedent(string(text), selectionOffset(corners)))
	if cmd.Run() != nil {
		return copyFailed(client, "tmux load-buffer failed")
	}
	return 0
}

// copyFailed says why nothing was copied, on the client named or the one
// tmux picks.
func copyFailed(client, why string) int {
	args := []string{"display-message"}
	if client != "" {
		args = append(args, "-c", client)
	}
	_, _ = execTmux{}.run(append(args, "tmux-tools copy dedent: "+why+", so nothing was copied"))
	return 1
}

// selectionOffset is the column the copy's first line starts at: the x of the
// selection's corner on its upper line, or the left one on a single line, and
// 0 for a rectangle or a copy without corners.
func selectionOffset(corners string) int {
	f := strings.SplitN(corners, ",", 5)
	if len(f) < 4 || (len(f) == 5 && f[4] == "1") {
		return 0
	}
	n := make([]int, 4)
	for i := range n {
		v, ok := digits(f[i])
		if !ok {
			return 0
		}
		n[i] = v
	}
	sx, sy, ex, ey := n[0], n[1], n[2], n[3]
	if sy < ey || (sy == ey && sx <= ex) {
		return sx
	}
	return ex
}

// digits reads a number written in digits only, as tmux writes a corner.
func digits(s string) (int, bool) {
	if s == "" {
		return 0, false
	}
	n := 0
	for _, c := range s {
		if c < '0' || c > '9' {
			return 0, false
		}
		n = n*10 + int(c-'0')
	}
	return n, true
}

// dedent drops the indentation the lines share, counting the first line's
// from off, the column it starts at. A line with nothing but spaces shares
// none and loses what it has of it. Lines end with a newline but the last, as
// awk joined them: a final newline ends the copy's last line rather than
// starting another.
func dedent(text string, off int) string {
	lines := strings.Split(text, "\n")
	if strings.HasSuffix(text, "\n") {
		lines = lines[:len(lines)-1]
	}
	shared := -1
	for i, l := range lines {
		if strings.Trim(l, " ") == "" {
			continue
		}
		ind := len(l) - len(strings.TrimLeft(l, " "))
		if i == 0 {
			ind += off
		}
		if shared < 0 || ind < shared {
			shared = ind
		}
	}
	var b strings.Builder
	for i, l := range lines {
		cut := 0
		if shared > 0 {
			cut = shared
			if i == 0 {
				cut -= off
			}
			cut = max(0, min(cut, len(l)))
		}
		b.WriteString(l[cut:])
		if i < len(lines)-1 {
			b.WriteByte('\n')
		}
	}
	return b.String()
}

// arg is the i-th argument, or nothing.
func arg(args []string, i int) string {
	if i < len(args) {
		return args[i]
	}
	return ""
}
