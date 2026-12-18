package main

import (
	"math"
	"sort"
	"strings"
	"time"
	"unicode"
)

// Ranking: each pane gets a keyword score (BM25F over its fields) and a
// meaning score: the cosine between the query's vector and its card's, or,
// for a pane its card doesn't describe, the nearer of its card's and its
// chunks' vectors (described). Each is scaled to 0..1 across the panes
// and the two are summed, alpha and 1-alpha of each (a weighted sum beat rank
// fusion in An Analysis of Fusion Functions for Hybrid Retrieval, Bruch et
// al. 2022, and its one weight can be tuned from a few logged picks:
// tmux-pane-search tune). The panes picked before for queries this one starts
// (picks.go) and the windows that had output lately then get a little more.
const (
	k1            = 1.2
	defaultAlpha  = 0.5
	pickWeight    = 0.35
	recentWeight  = 0.1
	recentScale   = time.Hour
	typoFactor    = 0.8
	prefixLimit   = 64
	minSemSpread  = 0.02
	snippetLength = 160
)

// query is what was typed: its finished words, and the last one while it is
// still being typed (none once the query ends in a space).
type query struct {
	raw      string
	finished []string
	partial  string
}

func parseQuery(raw string) query {
	q := query{raw: raw}
	var words []string
	var cur []rune
	for _, r := range strings.ToLower(raw) {
		if unicode.IsLetter(r) || unicode.IsDigit(r) {
			cur = append(cur, r)
			continue
		}
		if len(cur) > 0 {
			words = append(words, string(cur))
			cur = cur[:0]
		}
	}
	if len(cur) > 0 {
		q.partial = string(cur)
	}
	q.finished = words
	return q
}

// semanticText is what is embedded for the query: all its words, the one
// being typed included. That word is whole by the time the list is read
// before a space is typed after it, and left out until then it cost the
// search its pane: on 86 queries written for 31 panes, typed a key at a time
// and read as typed, the pane looked for came first 80% of the time without
// it and 84% with it (measured 2026-12-16).
func (q query) semanticText() string {
	return strings.TrimSpace(strings.Join(q.finished, " ") + " " + q.partial)
}

// result is a pane as ranked, with the chunk to land on (-1: the pane itself).
type result struct {
	pane                    *pane
	score                   float64
	lex, sem, picks, recent float64
	spot
}

// spot is where a search lands in a pane: a line of a chunk, and the line's
// text; chunk -1 for the pane itself.
type spot struct {
	chunk, line int
	snippet     string
}

// expansion is a word on the panes that a query word matches, and how much
// the match counts.
type expansion struct {
	word   string
	factor float64
}

func (c corpus) expand(q query) [][]expansion {
	var out [][]expansion
	for _, w := range q.finished {
		if _, ok := c.df[w]; ok {
			out = append(out, []expansion{{w, 1}})
			continue
		}
		var near []expansion
		for _, n := range c.near(w) {
			near = append(near, expansion{n, typoFactor})
		}
		out = append(out, near)
	}
	if q.partial != "" {
		var pre []expansion
		for _, w := range c.withPrefix(q.partial, prefixLimit) {
			pre = append(pre, expansion{w, 1})
		}
		out = append(out, pre)
	}
	return out
}

// bm25 is one word's BM25F score in a pane: its counts in each field, each
// weighted and normalised by the field's length, summed before saturating,
// as Robertson and Zaragoza's BM25F does.
func (c corpus) bm25(p *pane, word string) float64 {
	var tf float64
	for f := range nFields {
		n := p.tf[f][word]
		if n == 0 {
			continue
		}
		norm := 1.0
		if c.avgLen[f] > 0 {
			norm = 1 - fieldB[f] + fieldB[f]*float64(p.length[f])/c.avgLen[f]
		}
		tf += fieldWeight[f] * float64(n) / norm
	}
	if tf == 0 {
		return 0
	}
	df := float64(c.df[word])
	idf := math.Log(1 + (float64(c.n)-df+0.5)/(df+0.5))
	return idf * tf / (k1 + tf)
}

// ranking is what a search ranks with.
type ranking struct {
	corpus  corpus
	panes   []*pane
	vectors map[string][]float32
	qvec    []float32 // nil: no meaning score
	alpha   float64
	picks   map[string]float64 // weight of past picks, by pane
	now     time.Time
}

func (r ranking) rank(q query) []result {
	results := make([]result, len(r.panes))
	exps := r.corpus.expand(q)
	var maxLex float64
	minSem, maxSem := math.Inf(1), math.Inf(-1)
	for i, p := range r.panes {
		res := result{pane: p, chunk: -1}
		for _, alts := range exps {
			best := 0.0
			for _, e := range alts {
				best = max(best, e.factor*r.corpus.bm25(p, e.word))
			}
			res.lex += best
		}
		maxLex = max(maxLex, res.lex)
		res.sem = math.Inf(-1)
		if r.qvec != nil {
			if v, ok := r.vectors[p.cardKey]; ok {
				res.sem = float64(dot(r.qvec, v))
			}
			if !p.described() {
				for _, c := range p.chunks {
					if v, ok := r.vectors[c.key]; ok {
						res.sem = max(res.sem, float64(dot(r.qvec, v)))
					}
				}
			}
			if !math.IsInf(res.sem, -1) {
				minSem = min(minSem, res.sem)
				maxSem = max(maxSem, res.sem)
			}
		}
		res.picks = r.picks[p.id]
		age := r.now.Sub(p.info.activity)
		res.recent = math.Exp(-max(age, 0).Seconds() / recentScale.Seconds())
		results[i] = res
	}
	for i := range results {
		res := &results[i]
		lexN, semN := 0.0, 0.0
		if maxLex > 0 {
			lexN = res.lex / maxLex
		}
		if spread := maxSem - minSem; spread >= minSemSpread && !math.IsInf(res.sem, -1) {
			semN = (res.sem - minSem) / spread
		}
		res.score = fuse(r.alpha, lexN, semN, res.picks, res.recent)
		res.spot = r.landing(res.pane, exps, r.alpha*lexN >= (1-r.alpha)*semN)
	}
	sort.SliceStable(results, func(i, j int) bool {
		if results[i].score != results[j].score {
			return results[i].score > results[j].score
		}
		return results[i].pane.info.activity.After(results[j].pane.info.activity)
	})
	return results
}

// described tells whether a pane has a title or an AI name, which its card
// holds: its meaning score is then its card's alone, and its chunks only
// pick where the search lands. The best of a pane's chunks, some sixty of
// them where Claude wrote at length, is near almost any query in one pane
// or another, so those scores bunch up, and once scaled the ranking goes to
// whichever pane's output repeats the words typed. On 86 queries written for
// 31 panes, 15 of them dumped from a live server, the pane looked for came
// first 63% of the time with chunks and 80% without (measured 2026-12-16). A
// pane with neither, such as an untitled pane printing notes, has only its
// output to say what it is about.
func (p *pane) described() bool {
	return p.info.title != "" || p.info.windowLabel != "" || p.info.sessionLabel != ""
}

func fuse(alpha, lexN, semN, picks, recent float64) float64 {
	return alpha*lexN + (1-alpha)*semN + pickWeight*math.Log1p(picks) + recentWeight*recent
}

// landing picks the chunk a search lands on: the one with the most query
// words in it when the words decided the pane, the nearest in meaning when
// the meaning did and it is nearer than the card; none (-1) when it was the
// pane's title, names or place that matched.
func (r ranking) landing(p *pane, exps [][]expansion, byWords bool) spot {
	none := spot{chunk: -1}
	best, bestHits := -1, 0
	for i, terms := range p.chunkTerms {
		if hits := hitCount(terms, exps); hits > 0 && hits >= bestHits {
			best, bestHits = i, hits
		}
	}
	if byWords {
		if best < 0 {
			return none
		}
		return lineIn(p, best, exps)
	}
	if r.qvec == nil {
		return none
	}
	cardSim := math.Inf(-1)
	if v, ok := r.vectors[p.cardKey]; ok {
		cardSim = float64(dot(r.qvec, v))
	}
	near, nearSim := -1, cardSim
	for i, c := range p.chunks {
		if v, ok := r.vectors[c.key]; ok {
			if s := float64(dot(r.qvec, v)); s > nearSim {
				near, nearSim = i, s
			}
		}
	}
	if near < 0 {
		return none
	}
	return lineIn(p, near, exps)
}

// hitCount is how many of the query's words a set of words has.
func hitCount(words map[string]int, exps [][]expansion) int {
	hits := 0
	for _, alts := range exps {
		for _, e := range alts {
			if words[e.word] > 0 {
				hits++
				break
			}
		}
	}
	return hits
}

// lineIn lands on the chunk's line with the most query words in it, or on
// its first line that isn't blank.
func lineIn(p *pane, i int, exps [][]expansion) spot {
	c := p.chunks[i]
	at, bestHits := -1, 0
	for j := c.start; j < c.end; j++ {
		if strings.TrimSpace(p.lines[j]) == "" {
			continue
		}
		if at < 0 {
			at = j
		}
		if hits := hitCount(countTerms(terms(p.lines[j])), exps); hits > bestHits {
			at, bestHits = j, hits
		}
	}
	text := strings.TrimSpace(p.lines[at])
	if r := []rune(text); len(r) > snippetLength {
		text = string(r[:snippetLength]) + "…"
	}
	return spot{chunk: i, line: at - c.start, snippet: text}
}
