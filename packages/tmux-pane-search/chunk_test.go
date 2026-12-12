package main

import (
	"fmt"
	"testing"
)

// output makes n lines of varied output, as a busy pane prints.
func output(n, from int) []string {
	lines := make([]string, n)
	for i := range lines {
		lines[i] = fmt.Sprintf("building target %d: compiled %d objects in %dms", from+i, (from+i)*7%13, (from+i)*31%97)
	}
	return lines
}

func keys(chunks []chunk) map[string]bool {
	m := map[string]bool{}
	for _, c := range chunks {
		m[c.key] = true
	}
	return m
}

func TestChunksStartAtTurns(t *testing.T) {
	lines := []string{"$ make", "cc -o a a.c", "done", "> fix the launch menu", "⏺ I'll look at it.", "   reading menu.go"}
	chunks := chunkLines(lines, "")
	var starts []int
	for _, c := range chunks {
		starts = append(starts, c.start)
	}
	if fmt.Sprint(starts) != "[0 3 4]" {
		t.Errorf("chunks start at lines %v, want [0 3 4]: the prompt, the user's message and Claude's", starts)
	}
	if !chunks[0].closed || chunks[len(chunks)-1].closed {
		t.Error("every chunk but the last should be closed")
	}
}

func TestChunksSkipBlankAndCap(t *testing.T) {
	lines := append([]string{"", "  ", ""}, output(100, 0)...)
	for _, c := range chunkLines(lines, "") {
		if c.head == "" {
			t.Errorf("chunk %d-%d holds only blank lines", c.start, c.end)
		}
		if c.end-c.start > maxChunk {
			t.Errorf("chunk %d-%d is longer than %d lines", c.start, c.end, maxChunk)
		}
	}
}

// Output appended to a pane leaves every closed chunk as it was, so their
// vectors stay good; old lines dropped off the top change the first chunks
// only, until a boundary set by a line's text comes round again.
func TestChunksSurviveAppendAndDrop(t *testing.T) {
	lines := output(300, 0)
	before := chunkLines(lines, "p\n")
	appended := keys(chunkLines(append(append([]string{}, lines...), output(50, 300)...), "p\n"))
	for _, c := range before {
		if c.closed && !appended[c.key] {
			t.Errorf("closed chunk %d-%d changed when output was appended", c.start, c.end)
		}
	}
	dropped := keys(chunkLines(lines[37:], "p\n"))
	lost := 0
	for _, c := range before {
		if c.start >= 37 && !dropped[c.key] {
			lost++
		}
	}
	if lost > 2 {
		t.Errorf("dropping 37 lines from the top changed %d of the chunks below them, want at most 2", lost)
	}
}
