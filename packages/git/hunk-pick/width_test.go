package main

import "testing"

// TestTextWidth counts the columns a terminal draws: none for a control or
// combining character, two for a wide one, one otherwise.
func TestTextWidth(t *testing.T) {
	for s, want := range map[string]int{
		"abc": 3, "café": 4, "é": 1, "中文": 4, "한국": 4, "ｱ": 1, "Ａ": 2,
		"🎉": 2, "\x1b[1m": 3, "\x00\x1f\u0085": 0, "": 0,
	} {
		if got := textWidth(s); got != want {
			t.Errorf("textWidth(%q) = %d, want %d", s, got, want)
		}
	}
}

// TestAppendFit pads text to a width, or cuts it short with "..", never
// through a wide character, and with no dots under 3 columns.
func TestAppendFit(t *testing.T) {
	tests := []struct {
		s    string
		cols int
		want string
	}{
		{"ab", 5, "ab   "},
		{"abcde", 5, "abcde"},
		{"abcdef", 5, "abc.."},
		{"中中中", 5, "中.. "},
		{"中中中", 4, "中.."},
		{"abc", 2, "ab"},
		{"中", 1, " "},
		{"abc", 0, ""},
		{"abc", -3, ""},
	}
	for _, tt := range tests {
		if got := string(appendFit(nil, tt.s, tt.cols)); got != tt.want {
			t.Errorf("appendFit(%q, %d) = %q, want %q", tt.s, tt.cols, got, tt.want)
		}
	}
}

// TestClip cuts text to a number of bytes, at a character's start.
func TestClip(t *testing.T) {
	for _, tt := range []struct {
		s    string
		n    int
		want string
	}{
		{"abc", 5, "abc"}, {"abc", 2, "ab"}, {"aé", 2, "a"}, {"aé", 3, "aé"}, {"é", 0, ""},
	} {
		if got := clip(tt.s, tt.n); got != tt.want {
			t.Errorf("clip(%q, %d) = %q, want %q", tt.s, tt.n, got, tt.want)
		}
	}
}
