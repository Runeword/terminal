package main

import (
	"slices"
	"testing"
)

const grey, plain = "\033[38;2;83;94;115m", "\033[0m"

func TestListRows(t *testing.T) {
	cases := []struct {
		name, captured string
		want           []string
	}{
		{
			name:     "newest first, each text once, blanks left out",
			captured: " one\n \n two  \n one\n",
			want: []string{
				"%1\t3\t3\t1\t" + grey + "1:2 w" + plain + "\tone",
				"%1\t2\t2\t1\t" + grey + "1:2 w" + plain + "\ttwo",
			},
		},
		{
			// A row flagged W goes on into the next: one line, its rows kept.
			name:     "a wrapped line is one row, whole",
			captured: "W abcd\n ef\n gh\n",
			want: []string{
				"%1\t1\t2\t1\t" + grey + "1:2 w" + plain + "\tgh",
				"%1\t0\t0\t2\t" + grey + "1:2 w" + plain + "\tabcdef",
			},
		},
		{
			name:     "spaces kept where it wrapped",
			captured: "W ab  \n cd\n",
			want:     []string{"%1\t0\t0\t2\t" + grey + "1:2 w" + plain + "\tab  cd"},
		},
		{name: "nothing", captured: "", want: nil},
	}
	for _, c := range cases {
		if got := listRows("%1", "1:2 w", c.captured); !slices.Equal(got, c.want) {
			t.Errorf("%s:\n got  %q\n want %q", c.name, got, c.want)
		}
	}
}

func TestSearchedPanes(t *testing.T) {
	listed := "%1\t1\t1:1 a\t100\t\t\n" +
		"%2\t1\t1:2 bb\t300\t\t\n" +
		"%3\t2\t2:1 c\t200\t\t\n" +
		"%4\t1\t1:3 header\t400\t\t%5 %6\n" + // a header: left out
		"%5\tstacks\tstacks:1 x\t500\t%4\t\n" + // folded: under its header's window
		"%6\tstacks\tstacks:2 y\t50\t%9\t\n" + // its header gone: left out
		"%7\t1\t1:2 bb\t300\t\t\n"
	got := searchedPanes(listed, "%3")
	want := []searched{
		{pane: "%3", window: "2:1 c     ", activity: 9999999999},
		{pane: "%5", window: "1:3 header", activity: 400},
		{pane: "%2", window: "1:2 bb    ", activity: 300},
		{pane: "%7", window: "1:2 bb    ", activity: 300},
		{pane: "%1", window: "1:1 a     ", activity: 100},
	}
	if !slices.Equal(got, want) {
		t.Errorf("searchedPanes:\n got  %q\n want %q", got, want)
	}
}

func TestLineRow(t *testing.T) {
	captured := " zero\nW one\n one more\n two\n"
	cases := []struct {
		line, row int
		ok        bool
	}{
		{0, 0, true},
		{1, 1, true},
		{2, 3, true},
		{3, 0, false},
	}
	for _, c := range cases {
		row, ok := lineRow(captured, c.line)
		if row != c.row || ok != c.ok {
			t.Errorf("lineRow(%d) = %d, %v; want %d, %v", c.line, row, ok, c.row, c.ok)
		}
	}
}

func TestJumpArgs(t *testing.T) {
	cases := []struct {
		name               string
		row, hsize, height int
		gotoLine, down     string
	}{
		{"in the middle", 100, 200, 21, "110", "10"},
		{"near the top", 3, 200, 21, "200", "3"},
		{"at the top", 0, 200, 21, "200", ""},
		{"near the bottom", 218, 200, 21, "0", "18"},
	}
	for _, c := range cases {
		got := jumpArgs("%1", c.row, c.hsize, c.height)
		want := []string{"copy-mode", "-t", "%1", ";", "send", "-X", "-t", "%1", "goto-line", c.gotoLine, ";", "send", "-X", "-t", "%1", "top-line"}
		if c.down != "" {
			want = append(want, ";", "send", "-X", "-t", "%1", "-N", c.down, "cursor-down")
		}
		want = append(want, ";", "send", "-X", "-t", "%1", "set-mark")
		if !slices.Equal(got, want) {
			t.Errorf("%s:\n got  %q\n want %q", c.name, got, want)
		}
	}
}

func TestPreviewRows(t *testing.T) {
	// Three lines around the line, which takes the second and third, then
	// its rows again without colours.
	captured := "a\nB1\nB2\nc\nb1\nb2\n"
	got := previewRows(captured, 1, 2, 2, 4)
	want := []string{
		"",
		"a" + plain,
		"\033[38;2;255;255;255;48;2;20;41;38mb1  " + plain,
		"\033[38;2;255;255;255;48;2;20;41;38mb2  " + plain,
		"c" + plain,
	}
	if !slices.Equal(got, want) {
		t.Errorf("previewRows:\n got  %q\n want %q", got, want)
	}
}
