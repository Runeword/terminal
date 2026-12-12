package main

import (
	"strings"
	"unicode"
)

// terms splits text into the words the keyword ranking matches: lowercase
// runs of letters and digits, so that a path, a kebab-case or snake_case name
// and a flag come apart (openshell-nix: openshell, nix), and a camelCase word
// gives its parts after the whole (launchMenu: launchmenu, launch, menu).
func terms(text string) []string {
	var out []string
	var word []rune
	flush := func() {
		if len(word) == 0 {
			return
		}
		whole := strings.ToLower(string(word))
		out = append(out, whole)
		if parts := camelParts(word); len(parts) > 1 {
			for _, p := range parts {
				out = append(out, strings.ToLower(p))
			}
		}
		word = word[:0]
	}
	for _, r := range text {
		if unicode.IsLetter(r) || unicode.IsDigit(r) {
			word = append(word, r)
			continue
		}
		flush()
	}
	flush()
	return out
}

// camelParts cuts a word where a lowercase letter or a digit meets an
// uppercase one, and before the last capital of a run of them (HTTPServer:
// HTTP, Server).
func camelParts(word []rune) []string {
	var parts []string
	start := 0
	for i := 1; i < len(word); i++ {
		prev, cur := word[i-1], word[i]
		lowerToUpper := (unicode.IsLower(prev) || unicode.IsDigit(prev)) && unicode.IsUpper(cur)
		acronymEnd := unicode.IsUpper(prev) && unicode.IsUpper(cur) && i+1 < len(word) && unicode.IsLower(word[i+1])
		if lowerToUpper || acronymEnd {
			parts = append(parts, string(word[start:i]))
			start = i
		}
	}
	return append(parts, string(word[start:]))
}

// typoBudget is how many edits a finished query word may be away from a word
// on a pane and still match it: none under 5 letters, one from 5, two from 9.
func typoBudget(word string) int {
	switch n := len([]rune(word)); {
	case n >= 9:
		return 2
	case n >= 5:
		return 1
	}
	return 0
}

// editDistance is the optimal string alignment distance: insertions,
// deletions, substitutions and swaps of two neighbours, each one edit. It
// gives up past limit, returning limit+1.
func editDistance(a, b string, limit int) int {
	ra, rb := []rune(a), []rune(b)
	if d := len(ra) - len(rb); d > limit || -d > limit {
		return limit + 1
	}
	prev2 := make([]int, len(rb)+1)
	prev := make([]int, len(rb)+1)
	cur := make([]int, len(rb)+1)
	for j := range prev {
		prev[j] = j
	}
	for i := 1; i <= len(ra); i++ {
		cur[0] = i
		best := cur[0]
		for j := 1; j <= len(rb); j++ {
			cost := 1
			if ra[i-1] == rb[j-1] {
				cost = 0
			}
			cur[j] = min(prev[j]+1, cur[j-1]+1, prev[j-1]+cost)
			if i > 1 && j > 1 && ra[i-1] == rb[j-2] && ra[i-2] == rb[j-1] {
				cur[j] = min(cur[j], prev2[j-2]+1)
			}
			best = min(best, cur[j])
		}
		if best > limit {
			return limit + 1
		}
		prev2, prev, cur = prev, cur, prev2
	}
	return prev[len(rb)]
}
