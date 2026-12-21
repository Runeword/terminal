package main

import "testing"

func TestLinkUnderCursor(t *testing.T) {
	cases := []struct {
		name, hyperlink, word, want string
	}{
		{"marked link", "https://example.com/a?b=c", "text", "https://example.com/a?b=c"},
		{"marked link wins", "http://marked.example", "https://word.example", "http://marked.example"},
		{"no link marked", "", "https://example.com/path", "https://example.com/path"},
		{"not a web link", "file:///tmp/x", "word", ""},
		{"prose after it", "", "https://example.com/page.", "https://example.com/page"},
		{"several marks", "", "https://example.com/x!?',", "https://example.com/x"},
		{"in parentheses", "", "(https://example.com/x)", "https://example.com/x"},
		{"its own parentheses", "", "https://en.wikipedia.org/wiki/Go_(game)", "https://en.wikipedia.org/wiki/Go_(game)"},
		{"its own, then prose", "", "https://en.wikipedia.org/wiki/Go_(game)).", "https://en.wikipedia.org/wiki/Go_(game)"},
		{"in brackets", "", "[https://example.com/x]", "https://example.com/x"},
		{"ends at a quote", "", `"https://example.com/x"`, "https://example.com/x"},
		{"ends at a backslash", "", `https://example.com/x\y`, "https://example.com/x"},
		{"no link", "", "word", ""},
		{"nothing", "", "", ""},
	}
	for _, c := range cases {
		if got := linkUnderCursor(c.hyperlink, c.word); got != c.want {
			t.Errorf("%s: linkUnderCursor(%q, %q) = %q, want %q", c.name, c.hyperlink, c.word, got, c.want)
		}
	}
}
