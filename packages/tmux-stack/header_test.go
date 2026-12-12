package main

import (
	"bufio"
	"sort"
	"strings"
	"testing"
)

// TestRenderDrawsAsStackHeaderSh reads each header read of
// testdata/draws.txtar and wants what stack-header.sh's awk printed for it:
// the frame, then a line each for the * flag, @stack_working as read, the open
// pane, whether the stack is out of line and its state; and no draw for a read
// without its line ".", where awk exited 1.
func TestRenderDrawsAsStackHeaderSh(t *testing.T) {
	files := readArchive(t, "testdata/draws.txtar")
	var names []string
	for file := range files {
		if name, ok := strings.CutSuffix(file, ".in"); ok {
			names = append(names, name)
		}
	}
	if len(names) == 0 {
		t.Fatal("no draws")
	}
	sort.Strings(names)
	for _, name := range names {
		t.Run(name, func(t *testing.T) {
			h, ok := readHeader(bufio.NewReader(strings.NewReader(files[name+".in"])))
			if read := strings.TrimSpace(files[name+".status"]) == "0"; ok != read {
				t.Fatalf("readHeader ok = %v, want %v", ok, read)
			}
			if !ok {
				return
			}
			d := render(h)
			unsynced := ""
			if d.unsynced {
				unsynced = "1"
			}
			got := d.frame + "\n" + d.busy + "\n" + d.was + "\n" + d.open + "\n" + unsynced + "\n" + d.state + "\n"
			if want := files[name+".out"]; got != want {
				t.Errorf("drew %q\nwant %q", got, want)
			}
		})
	}
}

func TestHeaderArgs(t *testing.T) {
	got := strings.Join(headerArgs("%3"), " ")
	// The smoke test counts a header's calls by these: one per draw, which
	// reads and waits in one.
	if !strings.HasPrefix(got, "display -p -t %3 ") || !strings.Contains(got, " ; list-panes -a -F ") ||
		!strings.HasSuffix(got, " ; display -p . ; wait-for -E @stack%3") {
		t.Errorf("headerArgs = %q", got)
	}
}
