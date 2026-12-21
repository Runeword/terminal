package main

import "testing"

func TestSelectionOffset(t *testing.T) {
	cases := []struct {
		corners string
		want    int
	}{
		{"0,0,6,1,0", 0},
		{"2,0,6,1,0", 2}, // forwards: the start is on the upper line
		{"6,1,2,0,0", 2}, // backwards: the end is
		{"4,3,9,3,0", 4}, // one line: the left corner
		{"9,3,4,3,0", 4}, // one line, backwards
		{"2,0,6,1,1", 0}, // a rectangle starts its lines at its edge
		{"", 0},          // copy-command hands no corners
		{"#{selection_start_x},0,6,1,0", 0},
		{"2,0,6", 0},
	}
	for _, c := range cases {
		if got := selectionOffset(c.corners); got != c.want {
			t.Errorf("selectionOffset(%q) = %d, want %d", c.corners, got, c.want)
		}
	}
}

func TestDedent(t *testing.T) {
	cases := []struct {
		name, text string
		off        int
		want       string
	}{
		// The smoke test's cases, as copy-dedent.sh made them.
		{"whole lines", "  a\n    b", 0, "a\n  b"},
		{"past the margin", "a\n    b", 2, "a\n  b"},
		{"rectangle", "a\n  b", 0, "a\n  b"},
		{"mid-line", "bar baz\nnext", 4, "bar baz\nnext"},
		// A blank line shares no indentation and loses what it has of it.
		{"blank line", "  a\n\n   \n    b", 0, "a\n\n \n  b"},
		// A tab is no space: its line has no indentation to share.
		{"tab", "  a\n\tb", 0, "  a\n\tb"},
		// A final newline ends the last line, and blank lines before it stay.
		{"final newline", "  a\n  b\n", 0, "a\nb"},
		{"blank last lines", "  a\n\n\n", 0, "a\n\n"},
		{"nothing", "", 0, ""},
		{"spaces only", "   \n  ", 0, "   \n  "},
	}
	for _, c := range cases {
		if got := dedent(c.text, c.off); got != c.want {
			t.Errorf("%s: dedent(%q, %d) = %q, want %q", c.name, c.text, c.off, got, c.want)
		}
	}
}
