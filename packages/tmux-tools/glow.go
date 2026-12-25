package main

import (
	"fmt"
	"math"
	"math/rand/v2"
	"os"
	"slices"
	"strconv"
	"strings"
	"time"
)

// glowSteps is the length of the glow's clock: tmux shows a plan's frames
// 100 ms each, round from step 0 to 5999 every 10 minutes.
const glowSteps = 6000

// glowSettle is how long after a sweep's last frame a kick sets its plan
// again without the sweep: tmux draws by the clock read here, and this
// covers the time tmux takes to set the plan.
const glowSettle = 300 * time.Millisecond

// runGlow is tmux-tools glow <step>: the plan of the glow under the current
// window (tools/status.conf, @glow), which tmux only draws, a frame at a time.
//
//	glow plan [<session>]  plan the pulses of a session, or of every session
//	                       but stacks, from now on (a config load, a change of
//	                       the pulses' settings)
//	glow kick <session>    plan them after a sweep now (a switch), then again
//	                       without it once it is over
//	glow now               print the clock's step
func runGlow(args []string) {
	r := rand.New(rand.NewPCG(rand.Uint64(), rand.Uint64()))
	switch arg(args, 0) {
	case "plan":
		planGlow(execTmux{}, arg(args, 1), false, r, time.Sleep)
	case "kick":
		if arg(args, 1) != "" {
			planGlow(execTmux{}, arg(args, 1), true, r, time.Sleep)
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
// line, which a switch's sweep crosses.
type glowSettings struct {
	way                string // any, right, left, out or in: a switch's sweep
	speedMin, speedMax int    // cells a second: a switch's sweep
	pulseMin, pulseMax int    // steps a pulse lasts
	restMin, restMax   int    // steps the line is still between two pulses
	width              int    // cells
}

// glowInputs is the format that tmux expands, in a session, into the
// fields readGlowSettings takes.
const glowInputs = "#{@glow_way} #{@glow_speed_min} #{@glow_speed_max} #{@glow_pulse_min} #{@glow_pulse_max} #{@glow_rest_min} #{@glow_rest_max} #{w:#{E:@glow_line}}"

// readGlowSettings takes the settings from glowInputs as tmux expanded it,
// each that is missing or out of range as it is by default.
func readGlowSettings(line string) glowSettings {
	s := glowSettings{way: "any", speedMin: 30, speedMax: 40, pulseMin: 8, pulseMax: 12, restMin: 25, restMax: 55, width: 10}
	f := strings.Fields(line)
	if len(f) != 8 {
		return s
	}
	if f[0] == "right" || f[0] == "left" || f[0] == "out" || f[0] == "in" {
		s.way = f[0]
	}
	n := make([]int, 7)
	for i, v := range f[1:] {
		var err error
		if n[i], err = strconv.Atoi(v); err != nil {
			n[i] = -1
		}
	}
	if n[0] >= 1 && n[1] >= n[0] {
		s.speedMin, s.speedMax = n[0], n[1]
	}
	if n[2] >= 1 && n[3] >= n[2] {
		s.pulseMin, s.pulseMax = n[2], n[3]
	}
	if n[4] >= 0 && n[5] >= n[4] {
		s.restMin, s.restMax = n[4], n[5]
	}
	if n[6] >= 0 {
		s.width = n[6]
	}
	return s
}

// sweep is a switch's sweep: it starts at step start, its first frame lead
// steps into it, so that its light is on the part from that frame, and goes
// way (r, l, o or i) at rate cells a second until its light has left the
// part, steps steps in, the lead's among them. The zero sweep has no frames.
type sweep struct {
	start, lead, steps, rate int
	way                      byte
}

// glowKick is the sweep a switch starts at the step now, its way the
// setting's, or any of the four, at speedMin to speedMax cells a second.
func glowKick(now int, s glowSettings, r *rand.Rand) sweep {
	rate := s.speedMin + r.IntN(s.speedMax-s.speedMin+1)
	return sweep{start: now, lead: (10 + rate - 1) / rate, steps: glowSweep(s.width, rate), rate: rate, way: glowWay(s.way, r)}
}

// pulse is one glow of a plan: from step start, of the clock or past it,
// light comes out of the middle of the part and fades back, over steps
// steps (glowLight).
type pulse struct{ start, steps int }

// glowPulses are a session's pulses from the step from on, up to round the
// clock from the step now: each pulseMin to pulseMax steps long, the line
// still restMin to restMax steps between two.
func glowPulses(from, now int, s glowSettings, r *rand.Rand) []pulse {
	var pulses []pulse
	for start := from; start < now+glowSteps; {
		p := pulse{start: start, steps: s.pulseMin + r.IntN(s.pulseMax-s.pulseMin+1)}
		pulses = append(pulses, p)
		start += p.steps + s.restMin + r.IntN(s.restMax-s.restMin+1)
	}
	return pulses
}

// glowPlan is an entry for each step of the clock, by step, round from the
// step now: the sweep's (glowEntry), then each pulse's on a part width cells
// wide (glowLight), and "0", the line still, at every other step.
func glowPlan(now int, sw sweep, pulses []pulse, width int) []string {
	entries := make([]string, glowSteps)
	for i := range entries {
		entries[i] = "0"
	}
	for q := sw.lead; q < sw.steps && q-sw.lead < glowSteps; q++ {
		entries[(sw.start+q-sw.lead)%glowSteps] = glowEntry(sw.way, q, sw.rate)
	}
	for _, p := range pulses {
		for q := 0; q < p.steps && p.start+q < now+glowSteps; q++ {
			entries[(p.start+q)%glowSteps] = glowLight(q, p.steps, width)
		}
	}
	return entries
}

// glowShades are the letters an entry writes a cell's shade in, its index
// the shade + 10: in shadow, all of the way to the muted color of the line
// under the other windows (Q) to a tenth of it (H); the line's own color
// (r); and lit, a tenth of the way to the light of a sweep's band (h) to all
// of it (q). No color tmux paints in their place has one (tools/status.conf,
// @glow_paint).
const glowShades = "QPONMLKJIHrhijklmnopq"

// glowShadow is how far the ends of the part go into shadow while a pulse
// lights its middle, at the pulse's height: of the way to the muted color.
const glowShadow = 0.7

// glowReach is how far a pulse's light has spread by its end: the width of
// its Gaussian (the deviation), in widths of the part.
const glowReach = 0.3

// glowLight is the entry for step q of a pulse steps steps long on a part
// width cells wide: light diffusing from the middle of the part, brightest
// there and less each cell out (a Gaussian), the middle cells as bright as a
// sweep's band at the most, while the cells far from it go into shadow,
// darker and greyer, as if the light drew in from them. It comes up and goes
// back down on a cosine, spreading the while, from a cell or so either side
// of the middle to three tenths of the part. The entry is "g", the shade of
// the cells far from the middle, the left half's cells from its first one
// off that shade in to the middle, ".", and the right half's from the middle
// out to its last one off it (glowRing), so that tmux draws the light about
// the middle of the part, and the far shade to its ends, however wide the
// part is by then; "0" while every cell is at the line's color.
func glowLight(q, steps, width int) string {
	light := (1 - math.Cos(2*math.Pi*float64(q)/float64(steps))) / 2
	spread := 1 + (max(1.5, glowReach*float64(width))-1)*float64(q)/float64(max(1, steps-1))
	far := glowTenths(-glowShadow * light)
	// A cell's distance from the middle: half a cell for the two in the
	// middle of an even part, none for the middle one of an odd part, which
	// is the right half's first.
	first, firstLeft := 0.5, 0.5
	if width%2 != 0 {
		first, firstLeft = 0, 1
	}
	left := []byte(glowRing(width/2, firstLeft, first, light, spread, far))
	slices.Reverse(left)
	right := glowRing(width-width/2, first, first, light, spread, far)
	if far == 0 && len(left) == 0 && right == "" {
		return "0"
	}
	return "g" + glowShades[far+10:far+11] + string(left) + "." + right
}

// glowRing is the shade of the cells of a half of a part, cells of them,
// from the middle out (glowShades), up to the first one at the far shade,
// which the cells after it are at too. The first is first cells from the
// middle, each next one a cell further, and the one at distance d is light ×
// ((1 + glowShadow) g - glowShadow) of the way to the band's light, into
// shadow below none (glowTenths), where g = e^(-(d² - middle²)/2spread²) is 1
// at the middle cells, middle cells from the middle, and nears 0 far from
// them.
func glowRing(cells int, first, middle, light, spread float64, far int) string {
	b := make([]byte, 0, cells)
	for j := range cells {
		d := first + float64(j)
		g := math.Exp(-(d*d - middle*middle) / (2 * spread * spread))
		shade := glowTenths(light * ((1+glowShadow)*g - glowShadow))
		if shade == far {
			break
		}
		b = append(b, glowShades[shade+10])
	}
	return string(b)
}

// glowTenths is a shade, -1 to 1, in tenths, to the nearest one.
func glowTenths(shade float64) int {
	return max(-10, min(10, int(math.Round(10*shade))))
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
// way, its front edge on cell q × rate / 10 (rounded down), and the light on
// the cells it passed in the step, one at least ("r12.2").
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

// planGlow plans the session's glow, or every session's but stacks: its
// pulses round the clock, after a sweep at once for a kick. It sets each
// session's @glow_plan to the plan as frames, which tmux shows in turn,
// 100 ms each, on the clock the plan is made against (#{A:...}), and its
// @glow_token to this run's. A plan comes round every 10 minutes, so once a
// kick's sweep is over it sets the plan again without the sweep, unless
// another run has set one since (the token is that run's): a sweep comes on
// a switch alone. It sets the same pulses then, for the width the part has
// by then, which a label that came during the sweep may have changed. A plan
// is too long for a command line, so tmux reads the commands from a file
// (source-file), in one go. A session that is gone is left out, and with no
// clock, nothing is planned.
func planGlow(t runner, session string, kick bool, r *rand.Rand, sleep func(time.Duration)) {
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
	token := strconv.FormatUint(r.Uint64(), 36)
	var plans strings.Builder
	var kicks []glowKicked
	wait := 0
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
		s := readGlowSettings(line)
		var sw sweep
		from := now
		if kick {
			sw = glowKick(now, s, r)
			from += sw.steps - sw.lead + s.restMin + r.IntN(s.restMax-s.restMin+1)
		} else {
			from += r.IntN(s.restMax + 1)
		}
		pulses := glowPulses(from, now, s, r)
		fmt.Fprintf(&plans, "set-option -t '%s' @glow_plan '#{A:%s}'\nset-option -t '%s' @glow_token %s\n", id, strings.Join(glowPlan(now, sw, pulses, s.width), ","), id, token)
		if kick {
			kicks = append(kicks, glowKicked{id, now, pulses})
			wait = max(wait, min(sw.steps-sw.lead, glowSteps))
		}
	}
	if !sourceGlow(t, plans.String()) || len(kicks) == 0 {
		return
	}
	sleep(time.Duration(wait)*100*time.Millisecond + glowSettle)
	var settled strings.Builder
	for _, k := range kicks {
		line, err := t.run([]string{"display-message", "-p", "-t", k.id, glowInputs})
		if err != nil {
			continue
		}
		plan := glowPlan(k.now, sweep{}, k.pulses, readGlowSettings(line).width)
		fmt.Fprintf(&settled, "if-shell -F -t '%s' '#{==:#{@glow_token},%s}' { set-option -t '%s' @glow_plan '#{A:%s}' }\n", k.id, token, k.id, strings.Join(plan, ","))
	}
	sourceGlow(t, settled.String())
}

// glowKicked is a session a kick planned, at the step now, and its pulses,
// which the kick sets again once the sweep is over.
type glowKicked struct {
	id     string
	now    int
	pulses []pulse
}

// sourceGlow has tmux run the commands from a file, gone once tmux read it,
// and reports whether it did.
func sourceGlow(t runner, cmds string) bool {
	if cmds == "" {
		return false
	}
	f, err := os.CreateTemp("", "tmux-glow-*.conf")
	if err != nil {
		return false
	}
	defer func() { _ = os.Remove(f.Name()) }()
	if _, err = f.WriteString(cmds); err != nil {
		_ = f.Close()
		return false
	}
	if err = f.Close(); err != nil {
		return false
	}
	_, err = t.run([]string{"source-file", f.Name()})
	return err == nil
}
