package main

import (
	"math"
	"path/filepath"
	"testing"
	"time"
)

func TestPickWeights(t *testing.T) {
	dir := t.TempDir()
	l, err := openPickLog(filepath.Join(dir, "picks.jsonl"), "sock:1")
	if err != nil {
		t.Fatal(err)
	}
	week := int64(pickHalfLife / time.Second)
	for _, rec := range []pickRecord{
		{Time: testNow.Unix(), Query: "openshell launch menu", Pane: "%1"},
		{Time: testNow.Unix() - week, Query: "Openshell  Launch", Pane: "%1"},
		{Time: testNow.Unix(), Query: "openshell logs", Pane: "%2"},
	} {
		if err := l.add(rec); err != nil {
			t.Fatal(err)
		}
	}
	w := l.weights("openshell launch", testNow)
	if math.Abs(w["%1"]-1.5) > 1e-9 || w["%2"] != 0 {
		t.Errorf("weights = %v, want %%1 1.5 (a pick now, one a week old at half) and none for %%2", w)
	}
	// Reopened on another server, the log keeps its picks to itself.
	other, err := openPickLog(filepath.Join(dir, "picks.jsonl"), "sock:2")
	if err != nil {
		t.Fatal(err)
	}
	if w := other.weights("openshell", testNow); len(w) != 0 {
		t.Errorf("another server's picks count: %v", w)
	}
	again, err := openPickLog(filepath.Join(dir, "picks.jsonl"), "sock:1")
	if err != nil {
		t.Fatal(err)
	}
	if len(again.records) != 3 {
		t.Errorf("the log read back %d picks, want 3", len(again.records))
	}
}

func f(v float64) *float64 { return &v }

// tune finds the weight that puts the picked pane first: here the pane picked
// is a little nearer in meaning and far behind on keywords, so only weights
// under 0.2 rank it first (scaled, %1 has 1 and 0.83, %2 0.33 and 1).
func TestTune(t *testing.T) {
	var records []pickRecord
	for range 5 {
		records = append(records, pickRecord{Pane: "%2", Ranked: []pickFeatures{
			{Pane: "%1", Lex: 3, Sem: f(0.50)},
			{Pane: "%2", Lex: 1, Sem: f(0.60)},
			{Pane: "%3", Lex: 0, Sem: f(0.00)},
			{Pane: "%4", Lex: 0}, // no vector yet
		}})
	}
	best := tune(records)[0]
	if best.top1 != 1 || best.alpha >= 0.2 {
		t.Errorf("best weight %.2f puts the picked pane first %.0f%% of the time, want under 0.2 and 100%%", best.alpha, 100*best.top1)
	}
	if pos := replay(records[0], defaultAlpha); pos != 2 {
		t.Errorf("at the default weight the picked pane ranks %d, want 2", pos)
	}
}
