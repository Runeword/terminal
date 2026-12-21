package main

import (
	"path/filepath"
	"testing"
	"time"
)

func TestLockPath(t *testing.T) {
	tests := []struct {
		name, tmux, tmpdir string
		want               string
	}{
		{"the server $TMUX names", "/tmp/tmux-1000/default,1234,0", "/x", "/tmp/tmux-1000/default.stack.lock"},
		{"another socket", "/run/t/work,1,2", "", "/run/t/work.stack.lock"},
		{"no $TMUX: the default server", "", "/tmp/t", "/tmp/t/tmux-1000/default.stack.lock"},
		{"no $TMUX nor $TMUX_TMPDIR", "", "", "/tmp/tmux-1000/default.stack.lock"},
	}
	for _, tt := range tests {
		if got := lockPath(tt.tmux, tt.tmpdir, 1000); got != tt.want {
			t.Errorf("%s: lockPath = %q, want %q", tt.name, got, tt.want)
		}
	}
}

// TestLockTakesTurns: a second lock on the file waits, and gives up at its
// timeout, while the first is held, and gets it once the first's file closes,
// as it does when the step holding it exits.
func TestLockTakesTurns(t *testing.T) {
	path := filepath.Join(t.TempDir(), "default.stack.lock")
	first, ok := lock(path, time.Second)
	if !ok {
		t.Fatal("the first lock wasn't taken")
	}
	start := time.Now()
	second, ok := lock(path, 50*time.Millisecond)
	waited := time.Since(start)
	if second != nil {
		if err := second.Close(); err != nil {
			t.Fatal(err)
		}
	}
	if ok {
		t.Fatal("a second lock was taken while the first was held")
	}
	if waited < 50*time.Millisecond {
		t.Errorf("the second lock gave up after %v, before its timeout", waited)
	}
	if err := first.Close(); err != nil {
		t.Fatal(err)
	}
	third, ok := lock(path, time.Second)
	if !ok {
		t.Fatal("the lock wasn't taken once the first was let go")
	}
	if err := third.Close(); err != nil {
		t.Fatal(err)
	}
}
