package main

import (
	"fmt"
	"math/rand/v2"
	"os"
	"strconv"
	"strings"
)

// glowSteps is the length of the glow's clock: tmux shows a plan's frames
// 100 ms each, round from step 0 to 5999 every 10 minutes.
const glowSteps = 6000

// runGlow is tmux-tools glow <step>: the plan of the glow under the current
// window (tools/status.conf, @glow), which tmux only draws, a frame at a time.
//
//	glow plan [<session>]  plan the sweeps of a session, or of every session
//	                       but stacks, from now on (a config load, a change of
//	                       the glow's settings)
//	glow kick <session>    plan them with a sweep now (a switch)
//	glow now               print the clock's step
func runGlow(args []string) {
	r := rand.New(rand.NewPCG(rand.Uint64(), rand.Uint64()))
	switch arg(args, 0) {
	case "plan":
		planGlow(execTmux{}, arg(args, 1), false, r)
	case "kick":
		if arg(args, 1) != "" {
			planGlow(execTmux{}, arg(args, 1), true, r)
		}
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

// glowSettings are what a plan is made from: a session's settings
// (tools/status.conf), and the width of its current window's part of the
// line, which a sweep has to cross before the next one starts.
type glowSettings struct {
	way                  string // any, right, left, out or in
	speedMin, speedMax   int    // cells a second
	switchMin, switchMax int    // cells a second, of the sweep a switch starts
	gapMin, gapMax       int    // steps from one sweep's start to the next's
	width                int    // cells
}

// glowInputs is the format that tmux expands, in a session, into the
// fields readGlowSettings takes.
const glowInputs = "#{@glow_way} #{@glow_speed_min} #{@glow_speed_max} #{@glow_switch_speed_min} #{@glow_switch_speed_max} #{@glow_gap_min} #{@glow_gap_max} #{w:#{E:@glow_line}}"

// readGlowSettings takes the settings from glowInputs as tmux expanded it,
// each that is missing or out of range as it is by default.
func readGlowSettings(line string) glowSettings {
	s := glowSettings{way: "any", speedMin: 5, speedMax: 40, switchMin: 30, switchMax: 40, gapMin: 25, gapMax: 55, width: 10}
	f := strings.Fields(line)
	if len(f) != 8 {
		return s
	}
	if f[0] == "right" || f[0] == "left" || f[0] == "out" || f[0] == "in" {
		s.way = f[0]
	}
	n := make([]int, 7)
	for i, v := range f[1:] {
		n[i], _ = strconv.Atoi(v)
	}
	if n[0] >= 1 && n[1] >= n[0] {
		s.speedMin, s.speedMax = n[0], n[1]
	}
	if n[2] >= 1 && n[3] >= n[2] {
		s.switchMin, s.switchMax = n[2], n[3]
	}
	if n[4] >= 1 && n[5] >= n[4] {
		s.gapMin, s.gapMax = n[4], n[5]
	}
	if n[6] >= 0 {
		s.width = n[6]
	}
	return s
}

// sweep is one sweep of a plan: it starts at step start, of the clock or
// past it, its first step lead steps in, and lasts gap steps, the next one
// starting then; it goes way (r, l, o or i) at rate cells a second.
type sweep struct {
	start, lead, gap, rate int
	way                    byte
}

// glowSweeps are a session's sweeps from the step now on, round the clock. A
// sweep starts every gapMin to gapMax steps, each its own way and speed,
// speedMin to speedMax cells a second, or faster when that is too slow to
// cross the part before the next one starts. A kick starts one now, at
// switchMin to switchMax cells a second, a step or two in, so that its light
// is on the part from its first step; otherwise the line is still for up to
// a gap first.
func glowSweeps(now int, s glowSettings, kick bool, r *rand.Rand) []sweep {
	var sweeps []sweep
	start := now
	if !kick {
		start += r.IntN(s.gapMax + 1)
	}
	for start < now+glowSteps {
		sw := sweep{start: start, gap: s.gapMin + r.IntN(s.gapMax-s.gapMin+1), way: glowWay(s.way, r)}
		low, high := s.speedMin, s.speedMax
		switched := kick && len(sweeps) == 0
		if switched {
			low, high = s.switchMin, s.switchMax
		}
		sw.rate = glowFit(low+r.IntN(high-low+1), s.width, sw.gap)
		if switched {
			sw.lead = (10 + sw.rate - 1) / sw.rate
		}
		sweeps = append(sweeps, sw)
		start += sw.gap
	}
	return sweeps
}

// glowPlan is the sweeps as an entry for each step of the clock, by step:
// for a step of a sweep, its way, the cell its front edge is on, counted
// from where it came in, and the light's width, the cells the edge passed in
// that step, one at least ("r12.2"), up to the next sweep, as tmux draws the
// line still once the band is past the part; before the first, "-".
func glowPlan(now int, sweeps []sweep) []string {
	entries := make([]string, glowSteps)
	for i := range entries {
		entries[i] = "-"
	}
	for _, sw := range sweeps {
		for j := sw.start; j < sw.start+sw.gap && j < now+glowSteps; j++ {
			entries[j%glowSteps] = glowEntry(sw.way, j-sw.start+sw.lead, sw.rate)
		}
	}
	return entries
}

// glowWay is a sweep's way as an entry writes it: the setting's, or any of
// the four.
func glowWay(setting string, r *rand.Rand) byte {
	switch setting {
	case "right", "left", "out", "in":
		return setting[0]
	}
	return "rloi"[r.IntN(4)]
}

// glowEntry is the entry for step q of a sweep at rate cells a second: its
// front edge on cell q × rate / 10 (rounded down), the light on the cells it
// passed in the step, one at least.
func glowEntry(way byte, q, rate int) string {
	edge, before := q*rate/10, 0
	if q > 0 {
		before = (q - 1) * rate / 10
	}
	return fmt.Sprintf("%c%d.%d", way, edge, max(1, edge-before))
}

// glowSweep is how many steps a sweep at rate cells a second shows on a part
// width cells wide: until the edge behind the light is past its last cell.
func glowSweep(width, rate int) int {
	q := 0
	for {
		edge, before := q*rate/10, 0
		if q > 0 {
			before = (q - 1) * rate / 10
		}
		if edge-max(1, edge-before)-1 >= width {
			return q
		}
		q++
	}
}

// glowFit is the speed, rate or faster, at which a sweep leaves a part width
// cells wide within steps steps.
func glowFit(rate, width, steps int) int {
	for glowSweep(width, rate) > steps {
		rate++
	}
	return rate
}

// planGlow plans the session's sweeps, or every session's but stacks, and
// sets each session's @glow_plan to the plan as frames, which tmux shows in
// turn, 100 ms each, on the clock the plan is made against (#{A:...}). A
// plan is too long for a command line, so tmux reads the set-options from a
// file (source-file), in one go. A session that is gone is left out, and
// with no clock, nothing is planned.
func planGlow(t runner, session string, kick bool, r *rand.Rand) {
	sessions := []string{session}
	if session == "" {
		out, _ := t.run([]string{"list-sessions", "-F", "#{session_id} #{session_name}"})
		sessions = nil
		for _, line := range strings.Split(strings.TrimSpace(out), "\n") {
			if id, name, ok := strings.Cut(line, " "); ok && name != "stacks" {
				sessions = append(sessions, id)
			}
		}
	}
	var cmds strings.Builder
	for _, id := range sessions {
		line, err := t.run([]string{"display-message", "-p", "-t", id, glowInputs})
		if err != nil {
			continue
		}
		ms := monotonicMs()
		if ms < 0 {
			return
		}
		now := int(glowStep(ms))
		plan := glowPlan(now, glowSweeps(now, readGlowSettings(line), kick, r))
		fmt.Fprintf(&cmds, "set-option -t '%s' @glow_plan '#{A:%s}'\n", id, strings.Join(plan, ","))
	}
	if cmds.Len() == 0 {
		return
	}
	f, err := os.CreateTemp("", "tmux-glow-*.conf")
	if err != nil {
		return
	}
	defer func() { _ = os.Remove(f.Name()) }()
	if _, err := f.WriteString(cmds.String()); err != nil {
		_ = f.Close()
		return
	}
	if err := f.Close(); err != nil {
		return
	}
	_, _ = t.run([]string{"source-file", f.Name()})
}
