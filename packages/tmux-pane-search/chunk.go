package main

import (
	"crypto/sha256"
	"encoding/hex"
	"hash/fnv"
	"strings"
)

// A chunk is a run of a pane's lines, embedded as one text. Where one ends is
// set by the lines themselves, never by their position: a chunk starts at a
// prompt or a turn of Claude's, or after a line whose hash ends in three zero
// bits once the chunk has minChunk lines, and a chunk of maxChunk lines ends
// anyway. So output appended to a pane changes only its last chunk, and old
// lines tmux drops off the top only its first: the others keep their text,
// and with it their cached vector (vectors are keyed by text). Fixed windows
// counted from the top would all shift instead, and every vector go stale.
const (
	minChunk = 4
	maxChunk = 40
)

type chunk struct {
	start, end int    // its lines, as indexes into the pane's lines
	head       string // its first line that isn't blank
	text       string // its lines, joined
	key        string // the vector cache's key for its embedded text
	closed     bool   // a later chunk follows, so it won't grow
}

// turnMarks start a line that begins a turn: a shell prompt, or a message in
// Claude Code (> for the user's, ⏺ or ● for Claude's).
var turnMarks = []string{"❯", "➜", "λ ", "$ ", "% ", "> ", "⏺", "● ", "» "}

func isTurn(line string) bool {
	trimmed := strings.TrimLeft(line, " ")
	for _, m := range turnMarks {
		if strings.HasPrefix(trimmed, m) {
			return true
		}
	}
	return false
}

func cutsAfter(line string) bool {
	if strings.TrimSpace(line) == "" {
		return false
	}
	h := fnv.New32a()
	_, _ = h.Write([]byte(line))
	return h.Sum32()&7 == 0
}

// chunkLines cuts lines into chunks, leaving out those with nothing but
// blank lines. prefix goes before each chunk's text in what is embedded, and
// into its key.
func chunkLines(lines []string, prefix string) []chunk {
	var out []chunk
	emit := func(start, end int, closed bool) {
		head := ""
		for _, l := range lines[start:end] {
			if strings.TrimSpace(l) != "" {
				head = l
				break
			}
		}
		if head == "" {
			return
		}
		text := strings.Join(lines[start:end], "\n")
		out = append(out, chunk{start: start, end: end, head: head, text: text, key: vectorKey(prefix + text), closed: closed})
	}
	start := 0
	for i := 1; i < len(lines); i++ {
		n := i - start
		if isTurn(lines[i]) || (n >= minChunk && cutsAfter(lines[i-1])) || n >= maxChunk {
			emit(start, i, true)
			start = i
		}
	}
	if start < len(lines) {
		emit(start, len(lines), false)
	}
	return out
}

func vectorKey(text string) string {
	sum := sha256.Sum256([]byte(text))
	return hex.EncodeToString(sum[:12])
}
