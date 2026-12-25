package main

import (
	"slices"
	"strings"
	"testing"
)

// The step the glow's clock shows: tmux's frame, ms / 100, round 6000 steps.
func TestGlowStep(t *testing.T) {
	cases := []struct {
		name string
		ms   int64
		want int64
	}{
		{"the first frame", 0, 0},
		{"still the first frame", 99, 0},
		{"the second", 100, 1},
		{"the last step", 599_999, 5999},
		{"round again", 600_000, 0},
		{"days on", 3*86_400_000 + 123_456, 1234},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			if got := glowStep(c.ms); got != c.want {
				t.Errorf("glowStep(%d) = %d, want %d", c.ms, got, c.want)
			}
		})
	}
}

// calls records each tmux call as one line, its arguments space-separated.
type calls []string

func (c *calls) run(args []string) (string, error) {
	*c = append(*c, strings.Join(args, " "))
	return "", nil
}

// A kick sets the window's @glow_kick to the clock's step; with no window, or
// with no clock, it calls nothing.
func TestKick(t *testing.T) {
	cases := []struct {
		name   string
		window string
		ms     int64
		want   []string
	}{
		{"a window", "@3", 600_000 + 4_200, []string{"set-option -w -t @3 @glow_kick 42"}},
		{"no window", "", 4_200, nil},
		{"no clock", "@3", -1, nil},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			var got calls
			kick(&got, c.window, c.ms)
			if !slices.Equal(got, c.want) {
				t.Errorf("kick(%q, %d) called %q, want %q", c.window, c.ms, got, c.want)
			}
		})
	}
}

// The clock tmux counts its frames by reads, and goes on, never back.
func TestMonotonicMs(t *testing.T) {
	first := monotonicMs()
	if first < 0 {
		t.Fatalf("monotonicMs() = %d, want the clock", first)
	}
	if next := monotonicMs(); next < first {
		t.Errorf("monotonicMs() went back from %d to %d", first, next)
	}
}
