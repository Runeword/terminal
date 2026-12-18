package main

import (
	"strings"
	"testing"
	"time"
)

var testNow = time.Unix(1_800_000_000, 0)

func testPane(id, title, path, command string, lines []string, active time.Duration) *pane {
	info := paneInfo{
		id: id, session: "1", window: id[1:], windowName: command, title: title,
		path: path, command: command, activity: testNow.Add(-active),
	}
	return newPane(info, windowLabel(info), "", lines, testNow)
}

func ranked(r ranking, raw string) []string {
	var ids []string
	for _, res := range r.rank(parseQuery(raw)) {
		ids = append(ids, res.pane.id)
	}
	return ids
}

func newRanking(panes ...*pane) ranking {
	return ranking{
		corpus: newCorpus(panes), panes: panes, vectors: map[string][]float32{},
		alpha: defaultAlpha, now: testNow,
	}
}

func TestParseQuery(t *testing.T) {
	tests := []struct {
		raw, finished, partial, embedded string
	}{
		{"openshell launch me", "openshell launch", "me", "openshell launch me"},
		{"openshell launch ", "openshell launch", "", "openshell launch"},
		{"Launch-Menu", "launch", "menu", "launch menu"},
		{"opensh", "", "opensh", "opensh"},
		{"", "", "", ""},
	}
	for _, tt := range tests {
		q := parseQuery(tt.raw)
		finished := strings.Join(q.finished, " ")
		if finished != tt.finished || q.partial != tt.partial || q.semanticText() != tt.embedded {
			t.Errorf("parseQuery(%q) = finished %q, partial %q, embedded %q; want %q, %q, %q",
				tt.raw, finished, q.partial, q.semanticText(), tt.finished, tt.partial, tt.embedded)
		}
	}
}

func TestRankKeywords(t *testing.T) {
	menu := testPane("%1", "Openshell launch menu", "/home/u/openshell-nix", "claude", []string{"⏺ Reading launcher.go"}, time.Hour)
	logs := testPane("%2", "~/logs", "/home/u/logs", "zsh", []string{"$ grep launch menu openshell.log", "openshell launch menu opened"}, time.Minute)
	other := testPane("%3", "htop", "/home/u", "htop", []string{"CPU 3%"}, time.Second)
	r := newRanking(menu, logs, other)
	tests := []struct {
		name, query, first string
	}{
		{"a title outweighs the same words in output", "openshell launch menu", "%1"},
		{"the last word matches as a prefix", "opensh", "%1"},
		{"a finished word matches across a typo", "openshel lanuch ", "%1"},
		{"the folder counts", "nix", "%1"},
		{"no words: most recent output first", "", "%3"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := ranked(r, tt.query); got[0] != tt.first {
				t.Errorf("%q ranks %v, want %s first", tt.query, got, tt.first)
			}
		})
	}
}

// Words that appear on no pane rank by meaning alone.
func TestRankMeaning(t *testing.T) {
	a := testPane("%1", "alpha", "/a", "zsh", []string{"one"}, time.Hour)
	b := testPane("%2", "beta", "/b", "zsh", []string{"two"}, time.Hour)
	r := newRanking(a, b)
	r.qvec = []float32{1, 0, 0}
	r.vectors[a.cardKey] = []float32{0, 1, 0}
	r.vectors[b.cardKey] = []float32{0.9, 0.1, 0}
	if got := ranked(r, "words found nowhere "); got[0] != "%2" {
		t.Errorf("ranks %v, want %%2, the card nearest in meaning, first", got)
	}
	// A chunk nearer than the pane's card is where the search lands.
	r.vectors[b.chunks[0].key] = []float32{1, 0, 0}
	res := r.rank(parseQuery("words found nowhere "))
	if res[0].pane.id != "%2" || res[0].chunk != 0 {
		t.Errorf("lands on %s chunk %d, want %%2 chunk 0", res[0].pane.id, res[0].chunk)
	}
}

// A pane with a title or an AI name goes by its card, which they describe,
// not by a chunk nearer than it; a pane with neither, by the nearer of the
// two. Here %1's card is farther from the query than %2's, and its chunk
// nearer than both.
func TestRankMeaningCardOrChunks(t *testing.T) {
	tests := []struct {
		name, title, label, first string
	}{
		{"a titled pane goes by its card", "alpha", "", "%2"},
		{"a pane with an AI name goes by its card", "", "fix-ci", "%2"},
		{"a pane with neither goes by its output too", "", "", "%1"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			info := paneInfo{
				id: "%1", session: "1", window: "1", windowName: "zsh", windowLabel: tt.label,
				title: tt.title, path: "/a", command: "zsh", activity: testNow.Add(-time.Hour),
			}
			a := newPane(info, windowLabel(info), "", []string{"one"}, testNow)
			b := testPane("%2", "beta", "/b", "zsh", []string{"two"}, time.Hour)
			r := newRanking(a, b)
			r.qvec = []float32{1, 0, 0}
			r.vectors[a.cardKey] = []float32{0.6, 0.8, 0}
			r.vectors[a.chunks[0].key] = []float32{1, 0, 0}
			r.vectors[b.cardKey] = []float32{0.8, 0.6, 0}
			if got := ranked(r, "words found nowhere "); got[0] != tt.first {
				t.Errorf("ranks %v, want %s first", got, tt.first)
			}
		})
	}
}

func TestRankPicksAndLanding(t *testing.T) {
	a := testPane("%1", "build", "/p", "zsh", []string{"$ make", "error: launch failed"}, time.Hour)
	b := testPane("%2", "build", "/p", "zsh", []string{"$ make", "error: launch failed"}, time.Hour)
	r := newRanking(a, b)
	r.picks = map[string]float64{"%2": 1}
	res := r.rank(parseQuery("launch failed"))
	if res[0].pane.id != "%2" {
		t.Errorf("the pane picked before for the query should come first, got %s", res[0].pane.id)
	}
	if res[0].chunk < 0 || res[0].line != 1 || res[0].snippet != "error: launch failed" {
		t.Errorf("lands on chunk %d line %d with %q, want the line that matched, the chunk's second", res[0].chunk, res[0].line, res[0].snippet)
	}
	if res := r.rank(parseQuery("build ")); res[0].chunk != -1 {
		t.Errorf("a match on the title alone lands on chunk %d, want the pane itself (-1)", res[0].chunk)
	}
}
