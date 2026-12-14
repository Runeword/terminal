package main

import (
	"fmt"
	"path/filepath"
	"slices"
	"testing"
	"time"
)

// testServer is a daemon over panes with no model: keyword ranking only, as
// a daemon ranks until its indexer has made the vectors.
func testServer(t *testing.T, panes ...*pane) *server {
	t.Helper()
	picks, err := openPickLog(filepath.Join(t.TempDir(), "picks.jsonl"), "sock:1")
	if err != nil {
		t.Fatal(err)
	}
	s := &server{
		picks: picks, now: func() time.Time { return testNow },
		panes: map[string]*pane{}, order: panes, corpus: newCorpus(panes),
		vectors: map[string][]float32{}, alpha: defaultAlpha,
	}
	for _, p := range panes {
		s.panes[p.id] = p
	}
	return s
}

// A search leaves out the pane it runs from, and so does the pick it logs.
// The panes are those of "review fable": a long Fable review, titled for the
// review and naming its model on its banner and status line, and the pane
// where a question about it was being typed, short, which counts each of its
// words more and so came first on the words alone.
func TestSearchLeavesOutItsPane(t *testing.T) {
	var lines []string
	for i := range 60 {
		lines = append(lines, fmt.Sprintf("● Agent(review angle %d)", i), "  Reading the launcher and its tests")
	}
	lines = append(lines, "▝▜██████▀  Fable 5.2 with max effort · Claude Ultra", "  ctx 5%  Fable 5.2  permeance main")
	review := testPane("%1", "✳ Whole-repository code review", "/home/u/permeance", "claude", lines, time.Minute)
	asking := testPane("%2", "✳ Claude Code", "/home/u/terminal", "claude",
		[]string{"❯ when i type review fable it does not go to the fable code review"}, time.Second)
	other := testPane("%3", "htop", "/home/u", "htop", []string{"CPU 3%"}, time.Second)
	s := testServer(t, review, asking, other)
	tests := []struct {
		name, from, first string
		listed            []string
	}{
		{"from outside tmux, every pane", "", "", []string{"%1", "%2", "%3"}},
		{"from the asking pane, the review first", "%2", "%1", []string{"%1", "%3"}},
		{"from a pane gone since, every pane", "%9", "", []string{"%1", "%2", "%3"}},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			var ids []string
			for _, r := range s.search("review fable", tt.from) {
				ids = append(ids, r.pane.id)
			}
			sorted := slices.Sorted(slices.Values(ids))
			if !slices.Equal(sorted, tt.listed) || (tt.first != "" && ids[0] != tt.first) {
				t.Errorf("from %q ranks %v, want %v listed, %q first", tt.from, ids, tt.listed, tt.first)
			}
		})
	}
	if err := s.pick("%1", "review fable", "%2"); err != nil {
		t.Fatal(err)
	}
	for _, f := range s.picks.records[0].Ranked {
		if f.Pane == "%2" {
			t.Errorf("the pick logged the pane its search ran from: %+v", s.picks.records[0].Ranked)
		}
	}
}
