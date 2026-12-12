package main

import (
	"fmt"
	"slices"
	"testing"
)

func TestTerms(t *testing.T) {
	tests := []struct {
		text string
		want []string
	}{
		{"openshell-nix", []string{"openshell", "nix"}},
		{"launchMenu", []string{"launchmenu", "launch", "menu"}},
		{"HTTPServer v2", []string{"httpserver", "http", "server", "v2"}},
		{"/home/x/.config/tmux", []string{"home", "x", "config", "tmux"}},
		{"snake_case --dry-run", []string{"snake", "case", "dry", "run"}},
		{"Café ÜBER", []string{"café", "über"}},
		{"", nil},
	}
	for _, tt := range tests {
		t.Run(tt.text, func(t *testing.T) {
			if got := terms(tt.text); !slices.Equal(got, tt.want) {
				t.Errorf("terms(%q) = %q, want %q", tt.text, got, tt.want)
			}
		})
	}
}

func TestEditDistance(t *testing.T) {
	tests := []struct {
		a, b  string
		limit int
		want  int
	}{
		{"launch", "launch", 2, 0},
		{"lanuch", "launch", 2, 1}, // two neighbours swapped: one edit
		{"lunch", "launch", 2, 1},
		{"launc", "launch", 2, 1},
		{"kitten", "sitting", 2, 3}, // three edits: past the limit
		{"a", "abcdef", 2, 3},       // too far apart in length to try
	}
	for _, tt := range tests {
		t.Run(fmt.Sprintf("%s-%s", tt.a, tt.b), func(t *testing.T) {
			if got := editDistance(tt.a, tt.b, tt.limit); got != tt.want {
				t.Errorf("editDistance(%q, %q, %d) = %d, want %d", tt.a, tt.b, tt.limit, got, tt.want)
			}
		})
	}
}

func TestTypoBudget(t *testing.T) {
	for word, want := range map[string]int{"menu": 0, "launch": 1, "openshell": 2} {
		if got := typoBudget(word); got != want {
			t.Errorf("typoBudget(%q) = %d, want %d", word, got, want)
		}
	}
}
