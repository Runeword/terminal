package main

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

// The pick log: a line of JSON per search that went somewhere, the query, the
// pane picked and the scores the panes had then, in the state directory, and
// nothing else (no pane's text). Two uses:
//   - a pane picked before for a query this one starts gets a lift, as a
//     browser's address bar ranks the page typed before for the same letters
//     (re-finding: Teevan et al., Information Re-Retrieval, 2007). Picks
//     count only on the tmux server they were made on, pane ids being its
//     own, and lose half their weight a week;
//   - tune replays the picks with each weight between keyword and meaning
//     scores and keeps the one that puts the picked pane first most often.
const pickHalfLife = 7 * 24 * time.Hour

type pickRecord struct {
	Time   int64          `json:"t"`
	Server string         `json:"server"`
	Query  string         `json:"q"`
	Pane   string         `json:"pane"`
	Ranked []pickFeatures `json:"ranked"`
}

// pickFeatures is a pane's scores when the pick was made; Sem is absent when
// the pane had no vector yet (JSON has no -Inf).
type pickFeatures struct {
	Pane   string   `json:"pane"`
	Lex    float64  `json:"lex"`
	Sem    *float64 `json:"sem,omitempty"`
	Picks  float64  `json:"picks"`
	Recent float64  `json:"recent"`
}

// rankedFeatures is how many of the panes a pick logs, best first.
const rankedFeatures = 20

func stateDir() string {
	if d := os.Getenv("XDG_STATE_HOME"); d != "" {
		return filepath.Join(d, "tmux-pane-search")
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, ".local", "state", "tmux-pane-search")
}

type pickLog struct {
	mu      sync.Mutex
	path    string
	server  string
	records []pickRecord // this server's
}

func openPickLog(path, server string) (*pickLog, error) {
	l := &pickLog{path: path, server: server}
	f, err := os.Open(path)
	if errors.Is(err, os.ErrNotExist) {
		return l, nil
	}
	if err != nil {
		return nil, err
	}
	defer func() { _ = f.Close() }() // read only: nothing to lose
	all, err := readPicks(f)
	if err != nil {
		return nil, err
	}
	for _, r := range all {
		if r.Server == server {
			l.records = append(l.records, r)
		}
	}
	return l, nil
}

func readPicks(r io.Reader) ([]pickRecord, error) {
	var out []pickRecord
	sc := bufio.NewScanner(r)
	sc.Buffer(make([]byte, 64*1024), 4*1024*1024)
	for sc.Scan() {
		var rec pickRecord
		if json.Unmarshal(sc.Bytes(), &rec) == nil && rec.Pane != "" {
			out = append(out, rec)
		}
	}
	return out, sc.Err()
}

func (l *pickLog) add(rec pickRecord) error {
	l.mu.Lock()
	defer l.mu.Unlock()
	rec.Server = l.server
	l.records = append(l.records, rec)
	if err := os.MkdirAll(filepath.Dir(l.path), 0o700); err != nil {
		return err
	}
	f, err := os.OpenFile(l.path, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	line, err := json.Marshal(rec)
	if err != nil {
		_ = f.Close()
		return err
	}
	if _, err := f.Write(append(line, '\n')); err != nil {
		_ = f.Close()
		return err
	}
	return f.Close()
}

// weights gives the weight of past picks, by pane, for a query: each pick
// made with a query that starts with this one, by its age.
func (l *pickLog) weights(q string, now time.Time) map[string]float64 {
	key := normalQuery(q)
	if key == "" {
		return nil
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	out := map[string]float64{}
	for _, r := range l.records {
		if strings.HasPrefix(normalQuery(r.Query), key) {
			age := now.Sub(time.Unix(r.Time, 0))
			out[r.Pane] += math.Pow(0.5, max(age, 0).Hours()/pickHalfLife.Hours())
		}
	}
	return out
}

func normalQuery(q string) string { return strings.Join(strings.Fields(strings.ToLower(q)), " ") }

// tuneResult is how a weight between keyword and meaning scores did on the
// logged picks.
type tuneResult struct {
	alpha, top1, mrr float64
}

// tune replays the picks at each weight from 0 to 1, by twentieths, and
// gives them all, best first: the most picked panes ranked first, then the
// best mean reciprocal rank, then the weight nearest the default.
func tune(records []pickRecord) []tuneResult {
	var out []tuneResult
	for step := 0; step <= 20; step++ {
		alpha := float64(step) / 20
		var top1, mrr float64
		for _, rec := range records {
			pos := replay(rec, alpha)
			if pos == 1 {
				top1++
			}
			if pos > 0 {
				mrr += 1 / float64(pos)
			}
		}
		if n := float64(len(records)); n > 0 {
			top1, mrr = top1/n, mrr/n
		}
		out = append(out, tuneResult{alpha, top1, mrr})
	}
	sort.SliceStable(out, func(i, j int) bool {
		a, b := out[i], out[j]
		if a.top1 != b.top1 {
			return a.top1 > b.top1
		}
		if a.mrr != b.mrr {
			return a.mrr > b.mrr
		}
		return math.Abs(a.alpha-defaultAlpha) < math.Abs(b.alpha-defaultAlpha)
	})
	return out
}

// replay gives where a pick's pane ranks at weight alpha (1 for first), or 0
// when it wasn't among the panes logged.
func replay(rec pickRecord, alpha float64) int {
	var maxLex float64
	minSem, maxSem := math.Inf(1), math.Inf(-1)
	for _, f := range rec.Ranked {
		maxLex = max(maxLex, f.Lex)
		if f.Sem != nil {
			minSem, maxSem = min(minSem, *f.Sem), max(maxSem, *f.Sem)
		}
	}
	scores := make([]float64, len(rec.Ranked))
	for i, f := range rec.Ranked {
		lexN, semN := 0.0, 0.0
		if maxLex > 0 {
			lexN = f.Lex / maxLex
		}
		if spread := maxSem - minSem; spread >= minSemSpread && f.Sem != nil {
			semN = (*f.Sem - minSem) / spread
		}
		scores[i] = fuse(alpha, lexN, semN, f.Picks, f.Recent)
	}
	// A pane tied with the picked one counts as ahead of it: a weight that
	// only ties gets no credit for a coin flip.
	for i, f := range rec.Ranked {
		if f.Pane != rec.Pane {
			continue
		}
		pos := 1
		for j := range rec.Ranked {
			if j != i && scores[j] >= scores[i]-1e-9 {
				pos++
			}
		}
		return pos
	}
	return 0
}

// The weight tune -apply chose, kept beside the log; the default without one.
func alphaPath() string { return filepath.Join(stateDir(), "alpha") }

func loadAlpha() float64 {
	data, err := os.ReadFile(alphaPath())
	if err != nil {
		return defaultAlpha
	}
	a, err := strconv.ParseFloat(strings.TrimSpace(string(data)), 64)
	if err != nil || a < 0 || a > 1 {
		return defaultAlpha
	}
	return a
}

func saveAlpha(a float64) error {
	if err := os.MkdirAll(stateDir(), 0o700); err != nil {
		return err
	}
	return os.WriteFile(alphaPath(), []byte(fmt.Sprintf("%.2f\n", a)), 0o600)
}
