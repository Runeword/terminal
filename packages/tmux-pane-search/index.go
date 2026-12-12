package main

import (
	"path/filepath"
	"sort"
	"strings"
	"time"
)

// The fields of a pane the keyword ranking weighs, and how much: a word in
// the title (Claude's topic, or the shell's prompt and folder) or in an AI
// name says far more about what a pane is than one in its output.
const (
	fTitle = iota
	fAI
	fPlace
	fProgram
	fText
	nFields
)

var (
	fieldWeight = [nFields]float64{4, 3, 3, 2, 1}
	fieldB      = [nFields]float64{0.5, 0.5, 0.3, 0, 0.75}
)

// recentLines is how far back in a pane the search reads: its screen and the
// lines above it up to this many. The line search (Alt+/) reads it all.
const recentLines = 400

// pane is what the search knows of a pane. A changed pane gets a new one, so
// a search can read one without holding the lock.
type pane struct {
	id, label  string // label: the window as the bar shows it
	info       paneInfo
	branch     string
	lines      []string
	chunks     []chunk
	chunkTerms []map[string]int
	prefix     string // what each chunk's embedded text starts with
	card       string // its title, names and place, embedded as one text
	cardKey    string
	changed    time.Time // when its lines last changed
	tf         [nFields]map[string]int
	length     [nFields]int
}

func newPane(info paneInfo, label, branch string, lines []string, changed time.Time) *pane {
	p := &pane{id: info.id, label: label, info: info, branch: branch, lines: lines, changed: changed}
	folder := filepath.Base(info.path)
	windowName := info.windowLabel
	if windowName == "" {
		windowName = info.windowName
	}
	p.prefix = windowName + " · " + folder + "\n"
	var parts []string
	for _, s := range []string{info.title, info.windowLabel, info.sessionLabel} {
		if s != "" {
			parts = append(parts, s)
		}
	}
	place := "folder " + folder + " (" + info.path + ")"
	if branch != "" {
		place += ", branch " + branch
	}
	parts = append(parts, place, "program "+info.command)
	p.card = strings.Join(parts, ". ")
	p.cardKey = vectorKey(p.card)

	p.chunks = chunkLines(lines, p.prefix)
	p.chunkTerms = make([]map[string]int, len(p.chunks))
	for i, c := range p.chunks {
		p.chunkTerms[i] = countTerms(terms(c.text))
	}
	fields := [nFields]string{
		fTitle:   info.title,
		fAI:      info.windowLabel + " " + info.sessionLabel,
		fPlace:   info.path + " " + branch,
		fProgram: info.command,
		fText:    strings.Join(lines, "\n"),
	}
	for f, text := range fields {
		words := terms(text)
		p.tf[f] = countTerms(words)
		p.length[f] = len(words)
	}
	return p
}

func countTerms(words []string) map[string]int {
	m := make(map[string]int, len(words))
	for _, w := range words {
		m[w]++
	}
	return m
}

// corpus holds what the keyword ranking needs across panes: how many panes
// have each word (its rarity weighs it), the fields' average lengths, and
// every word, sorted, for prefix and typo matches.
type corpus struct {
	n      int
	df     map[string]int
	avgLen [nFields]float64
	vocab  []string
}

func newCorpus(panes []*pane) corpus {
	c := corpus{n: len(panes), df: map[string]int{}}
	var total [nFields]int
	for _, p := range panes {
		seen := map[string]bool{}
		for f := range nFields {
			total[f] += p.length[f]
			for w := range p.tf[f] {
				if !seen[w] {
					seen[w] = true
					c.df[w]++
				}
			}
		}
	}
	for f := range nFields {
		if len(panes) > 0 {
			c.avgLen[f] = float64(total[f]) / float64(len(panes))
		}
	}
	c.vocab = make([]string, 0, len(c.df))
	for w := range c.df {
		c.vocab = append(c.vocab, w)
	}
	sort.Strings(c.vocab)
	return c
}

// withPrefix gives the words that start with prefix, up to limit of them.
func (c corpus) withPrefix(prefix string, limit int) []string {
	i := sort.SearchStrings(c.vocab, prefix)
	var out []string
	for ; i < len(c.vocab) && strings.HasPrefix(c.vocab[i], prefix) && len(out) < limit; i++ {
		out = append(out, c.vocab[i])
	}
	return out
}

// near gives the words within word's typo budget of it.
func (c corpus) near(word string) []string {
	budget := typoBudget(word)
	if budget == 0 {
		return nil
	}
	var out []string
	for _, w := range c.vocab {
		if editDistance(word, w, budget) <= budget {
			out = append(out, w)
		}
	}
	return out
}
