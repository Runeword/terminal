package main

import (
	"fmt"
	"strconv"
)

// glowSteps is the length of the glow's clock (tools/status.conf,
// @glow_clock): tmux shows its frames 100 ms each, round from 0 to 5999
// every 10 minutes.
const glowSteps = 6000

// runGlow is tmux-tools glow <step>: what the glow under the current window
// (tools/status.conf, @glow) needs from outside tmux, which reads its clock,
// the frames of the bar, while it draws the bar alone.
//
//	glow kick <window>   start a sweep under <window> now: its @glow_kick
//	                     set to the clock's step (the hooks on a switch)
//	glow now             print the clock's step
func runGlow(args []string) {
	switch arg(args, 0) {
	case "kick":
		kick(execTmux{}, arg(args, 1), monotonicMs())
	case "now":
		if ms := monotonicMs(); ms >= 0 {
			fmt.Println(glowStep(ms))
		}
	}
}

// glowStep is the step the glow's clock shows at ms milliseconds of the
// monotonic clock, which tmux's frames count (get_timer, tmux.c): the
// frame's number, ms / 100, round the clock's steps.
func glowStep(ms int64) int64 {
	return ms / 100 % glowSteps
}

// kick sets the window's @glow_kick to the clock's step at ms, from which the
// glow sweeps under it. A window that is gone, or a clock that couldn't be
// read (ms < 0), leaves it as it is.
func kick(t runner, window string, ms int64) {
	if window == "" || ms < 0 {
		return
	}
	_, _ = t.run([]string{"set-option", "-w", "-t", window, "@glow_kick", strconv.FormatInt(glowStep(ms), 10)})
}
