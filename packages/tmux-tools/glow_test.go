package main

import (
	"errors"
	"math/rand/v2"
	"os"
	"regexp"
	"slices"
	"strings"
	"testing"
	"time"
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

// The settings as tmux expands glowInputs, each missing or out of range one
// as it is by default.
func TestReadGlowSettings(t *testing.T) {
	defaults := glowSettings{way: "any", speedMin: 30, speedMax: 40, pulseMin: 8, pulseMax: 12, restMin: 25, restMax: 55, width: 10}
	with := func(f func(*glowSettings)) glowSettings {
		s := defaults
		f(&s)
		return s
	}
	cases := []struct {
		name, line string
		want       glowSettings
	}{
		{"all set", "out 10 20 4 8 30 40 7\n", glowSettings{way: "out", speedMin: 10, speedMax: 20, pulseMin: 4, pulseMax: 8, restMin: 30, restMax: 40, width: 7}},
		{"any way", "any 30 40 8 12 25 55 12", with(func(s *glowSettings) { s.width = 12 })},
		{"an unknown way", "up 30 40 8 12 25 55 12", with(func(s *glowSettings) { s.width = 12 })},
		{"speeds the wrong way round", "right 40 30 8 12 25 55 12", with(func(s *glowSettings) { s.way, s.width = "right", 12 })},
		{"no pulse", "right 30 40 0 0 25 55 12", with(func(s *glowSettings) { s.way, s.width = "right", 12 })},
		{"no rest, pulses back to back", "right 30 40 8 12 0 0 12", with(func(s *glowSettings) { s.way, s.restMin, s.restMax, s.width = "right", 0, 0, 12 })},
		{"a rest that is no number", "right 30 40 8 12 x 55 12", with(func(s *glowSettings) { s.way, s.width = "right", 12 })},
		{"settings missing", " 6", defaults},
		{"nothing", "", defaults},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			if got := readGlowSettings(c.line); got != c.want {
				t.Errorf("readGlowSettings(%q) = %+v, want %+v", c.line, got, c.want)
			}
		})
	}
}

// A step of a sweep: its front edge on cell q × rate / 10, the light as wide
// as the cells the edge passed in the step, one at least.
func TestGlowEntry(t *testing.T) {
	cases := []struct {
		way     byte
		q, rate int
		want    string
	}{
		{'r', 0, 20, "r0.1"},
		{'r', 1, 20, "r2.2"},
		{'r', 4, 20, "r8.2"},
		{'l', 1, 10, "l1.1"},
		{'o', 1, 5, "o0.1"},
		{'o', 2, 5, "o1.1"},
		{'i', 1, 15, "i1.1"},
		{'i', 2, 15, "i3.2"},
		{'r', 3, 40, "r12.4"},
	}
	for _, c := range cases {
		if got := glowEntry(c.way, c.q, c.rate); got != c.want {
			t.Errorf("glowEntry(%c, %d, %d) = %q, want %q", c.way, c.q, c.rate, got, c.want)
		}
	}
}

// How many steps a sweep shows on a part: until the edge behind the light is
// past the part's last cell.
func TestGlowSweep(t *testing.T) {
	cases := []struct {
		width, rate, want int
	}{
		{6, 20, 5},
		{6, 10, 8},
		{6, 5, 16},
		{3, 20, 3},
		{0, 20, 2},
		{30, 40, 9},
	}
	for _, c := range cases {
		if got := glowSweep(c.width, c.rate); got != c.want {
			t.Errorf("glowSweep(%d, %d) = %d, want %d", c.width, c.rate, got, c.want)
		}
	}
}

// A switch's sweep, whatever the draw: now, its way the setting's, its speed
// in range, its first frame the first with its light on the part, and as
// long as it takes to leave the part.
func TestGlowKick(t *testing.T) {
	settings := []glowSettings{
		{way: "any", speedMin: 30, speedMax: 40, width: 10},
		{way: "out", speedMin: 20, speedMax: 20, width: 6},
		{way: "left", speedMin: 5, speedMax: 5, width: 40},
	}
	for _, s := range settings {
		for seed := range uint64(20) {
			now := int(seed * 299 % glowSteps)
			sw := glowKick(now, s, rand.New(rand.NewPCG(seed, 7)))
			if sw.start != now {
				t.Errorf("%+v seed %d: %+v starts at %d, now %d", s, seed, sw, sw.start, now)
			}
			if (s.way != "any" && sw.way != s.way[0]) || !strings.ContainsRune("rloi", rune(sw.way)) {
				t.Errorf("%+v seed %d: %+v goes %c", s, seed, sw, sw.way)
			}
			if sw.rate < s.speedMin || sw.rate > s.speedMax {
				t.Errorf("%+v seed %d: %+v at %d cells a second", s, seed, sw, sw.rate)
			}
			if strings.HasPrefix(glowEntry(sw.way, sw.lead, sw.rate)[1:], "0.") || !strings.HasPrefix(glowEntry(sw.way, sw.lead-1, sw.rate)[1:], "0.") {
				t.Errorf("%+v seed %d: %+v's first frame %s, the one before %s", s, seed, sw, glowEntry(sw.way, sw.lead, sw.rate), glowEntry(sw.way, sw.lead-1, sw.rate))
			}
			if sw.steps != glowSweep(s.width, sw.rate) || sw.steps <= sw.lead {
				t.Errorf("%+v seed %d: %+v lasts %d steps", s, seed, sw, sw.steps)
			}
		}
	}

	// Any way: all four come, at speeds that vary.
	ways, rates := map[byte]bool{}, map[int]bool{}
	for seed := range uint64(40) {
		sw := glowKick(0, settings[0], rand.New(rand.NewPCG(seed, 2)))
		ways[sw.way], rates[sw.rate] = true, true
	}
	if len(ways) != 4 || len(rates) < 5 {
		t.Errorf("any way, 30 to 40 cells a second: ways %v, %d speeds", ways, len(rates))
	}
}

// A pulse's light, as an entry: none at its first step; then light out of
// the middle of the part, brightest there and less each cell out, the cells
// far from it in shadow, coming up to all of the band's light and back down,
// spreading the while. A part of six cells through a pulse of 20 steps, as
// awk works it out; and on parts of any width, the two halves the same about
// the middle, darker each cell out down to the far shade, which the rest of
// the part is at, as many cells as the half at most, the middle at all of
// the light halfway through, and, on a part of eight cells or more, the far
// shade a shadow then, and more cells lit three quarters of the way than a
// quarter of it.
func TestGlowLight(t *testing.T) {
	want := strings.Fields("0 0 gHrh.hr gHri.ir gIrj.jr gJIhl.lhI gLJhn.nhJ gMJio.oiJ gMJip.piJ gNJjq.qjJ gNJjq.qjJ gNJkq.qkJ gMIkp.pkI gMIjo.ojI gLHjn.njH gKHil.liH gIrij.jir gHrhi.ihr gHrhh.hhr 0")
	for q, w := range want {
		if got := glowLight(q, 20, 6); got != w {
			t.Errorf("glowLight(%d, 20, 6) = %q, want %q", q, got, w)
		}
	}
	shade := func(c byte) int { return strings.IndexByte(glowShades, c) - 10 }
	entry := regexp.MustCompile(`^(0|g([H-Qr])([H-Qrh-q]*)\.([H-Qrh-q]*))$`)
	for width := 1; width <= 40; width++ {
		for _, steps := range []int{4, 8, 12, 20} {
			lit := make([]int, steps)
			for q := range steps {
				e := glowLight(q, steps, width)
				m := entry.FindStringSubmatch(e)
				if m == nil {
					t.Fatalf("glowLight(%d, %d, %d) = %q", q, steps, width, e)
				}
				far, left, right := m[2], []byte(m[3]), m[4]
				slices.Reverse(left)
				mirror := right
				if width%2 != 0 && mirror != "" {
					mirror = mirror[1:]
				}
				if string(left) != mirror || len(left) > width/2 || len(right) > width-width/2 {
					t.Fatalf("glowLight(%d, %d, %d) = %q: the halves", q, steps, width, e)
				}
				for i := range right {
					if (i > 0 && shade(right[i]) > shade(right[i-1])) || shade(right[i]) <= shade(far[0]) {
						t.Fatalf("glowLight(%d, %d, %d) = %q: lighter further out", q, steps, width, e)
					}
				}
				if q == 0 && e != "0" {
					t.Errorf("glowLight(0, %d, %d) = %q, want none", steps, width, e)
				}
				for i := range right {
					if shade(right[i]) > 0 {
						lit[q]++
					}
				}
				if q != steps/2 {
					continue
				}
				if !strings.HasPrefix(right, "q") {
					t.Errorf("glowLight(%d, %d, %d) = %q: the middle short of all the light", q, steps, width, e)
				}
				if width >= 8 && shade(far[0]) >= 0 {
					t.Errorf("glowLight(%d, %d, %d) = %q: the far cells out of shadow", q, steps, width, e)
				}
			}
			if width >= 8 && steps >= 12 && lit[3*steps/4] <= lit[steps/4] {
				t.Errorf("a pulse of %d steps on %d cells lights %d cells of a half a quarter of the way and %d three quarters of it", steps, width, lit[steps/4], lit[3*steps/4])
			}
		}
	}
}

// The pulses of a plan, whatever the draw: the first from the step given,
// each pulseMin to pulseMax steps long and restMin to restMax steps after the
// one before, up to round the clock; none from round it on.
func TestGlowPulses(t *testing.T) {
	settings := []glowSettings{
		{pulseMin: 8, pulseMax: 12, restMin: 25, restMax: 55},
		{pulseMin: 4, pulseMax: 4, restMin: 0, restMax: 0},
		{pulseMin: 8, pulseMax: 30, restMin: 1, restMax: 300},
	}
	for _, s := range settings {
		for seed := range uint64(20) {
			now := int(seed * 299 % glowSteps)
			from := now + int(seed*7)
			pulses := glowPulses(from, now, s, rand.New(rand.NewPCG(seed, 7)))
			if len(pulses) == 0 || pulses[0].start != from {
				t.Fatalf("%+v seed %d: from %d, the pulses %v", s, seed, from, pulses)
			}
			for i, p := range pulses {
				if p.steps < s.pulseMin || p.steps > s.pulseMax {
					t.Errorf("%+v seed %d: pulse %d lasts %d steps", s, seed, i, p.steps)
				}
				if i == 0 {
					continue
				}
				if rest := p.start - pulses[i-1].start - pulses[i-1].steps; rest < s.restMin || rest > s.restMax {
					t.Errorf("%+v seed %d: pulse %d comes %d steps after the one before", s, seed, i, rest)
				}
			}
			last := pulses[len(pulses)-1]
			if last.start >= now+glowSteps || last.start+last.steps+s.restMax < now+glowSteps {
				t.Errorf("%+v seed %d: the last pulse %+v, now %d", s, seed, last, now)
			}
			if late := glowPulses(now+glowSteps, now, s, rand.New(rand.NewPCG(seed, 7))); len(late) != 0 {
				t.Errorf("%+v seed %d: from round the clock, %v", s, seed, late)
			}
		}
	}
}

// The plan: an entry a step, by the clock's step, round from now; the
// sweep's frames from its lead on, the pulses' light on the part, and "0"
// between, a pulse cut short where the plan comes round to the sweep.
func TestGlowPlan(t *testing.T) {
	now, width := 5990, 6
	sw := sweep{start: 5990, lead: 1, steps: 5, rate: 20, way: 'r'}
	pulses := []pulse{{start: 5998, steps: 4}, {start: 6010, steps: 8}, {start: 11985, steps: 8}}
	want := map[int]string{
		5990: "r2.2",
		5991: "r4.2",
		5992: "r6.2",
		5993: "r8.2",
		5994: "0",
		5997: "0",
		5998: glowLight(0, 4, width),
		5999: glowLight(1, 4, width),
		0:    glowLight(2, 4, width),
		1:    glowLight(3, 4, width),
		2:    "0",
		9:    "0",
		10:   glowLight(0, 8, width),
		14:   glowLight(4, 8, width),
		17:   glowLight(7, 8, width),
		18:   "0",
		5985: glowLight(0, 8, width),
		5989: glowLight(4, 8, width),
	}
	if want[0] == "0" || want[14] == "0" || want[5989] == "0" {
		t.Fatalf("the pulses light nothing: %v", want)
	}
	valid := regexp.MustCompile(`^(0|g[H-Qr][H-Qrh-q]*\.[H-Qrh-q]*|[rloi][0-9]+\.[0-9]+)$`)
	for _, c := range []struct {
		name string
		sw   sweep
	}{{"with the sweep", sw}, {"without it", sweep{}}} {
		t.Run(c.name, func(t *testing.T) {
			plan := glowPlan(now, c.sw, pulses, width)
			if len(plan) != glowSteps {
				t.Fatalf("%d entries, want %d", len(plan), glowSteps)
			}
			for step, entry := range want {
				if c.sw.steps == 0 && strings.ContainsAny(entry[:1], "rloi") {
					entry = "0"
				}
				if plan[step] != entry {
					t.Errorf("plan[%d] = %q, want %q", step, plan[step], entry)
				}
			}
			for i, e := range plan {
				if !valid.MatchString(e) {
					t.Fatalf("plan[%d] = %q", i, e)
				}
			}
		})
	}
}

// glowTmux plays tmux for planGlow: it lists sessions 1, stacks and work,
// expands glowInputs, the settings of a sweep four frames long and pulses of
// four steps on a part of six cells, or of widths in turn, for each session
// but $9, which is gone, and keeps what each source-file it runs has it run,
// and the file's name.
type glowTmux struct {
	calls, files, sourced []string
	widths                []string
}

func (g *glowTmux) run(args []string) (string, error) {
	g.calls = append(g.calls, args[0])
	switch args[0] {
	case "list-sessions":
		return "$1 1\n$2 stacks\n$3 work\n", nil
	case "display-message":
		if args[3] == "$9" {
			return "", errors.New("can't find session: $9")
		}
		width := "6"
		if len(g.widths) > 0 {
			width, g.widths = g.widths[0], g.widths[1:]
		}
		return "right 20 20 4 4 3 3 " + width + "\n", nil
	case "source-file":
		b, err := os.ReadFile(args[1])
		g.files = append(g.files, args[1])
		g.sourced = append(g.sourced, string(b))
		return "", err
	}
	return "", nil
}

// The frames of a plan line, set-option or the if-shell it is in.
func glowFrames(t *testing.T, line string) []string {
	t.Helper()
	_, plan, ok := strings.Cut(line, "@glow_plan '#{A:")
	plan, _, ok2 := strings.Cut(plan, "}'")
	if !ok || !ok2 {
		t.Fatalf("plan line %q", line[:min(len(line), 80)])
	}
	return strings.Split(plan, ",")
}

// planGlow sets the plan and the token of each session but stacks, or of the
// one it is given, in one source-file, the file gone once tmux read it, the
// plans pulses alone; a kick's plan has a sweep first, and once it is over,
// the same plan without it, if the token is still the kick's, its pulses for
// the width the part has by then (a label came during the sweep: twelve
// cells, halves longer than a part of six has).
func TestPlanGlow(t *testing.T) {
	still := regexp.MustCompile(`^(0|g[H-Qr][H-Qrh-q]*\.[H-Qrh-q]*)$`)
	sweeping := regexp.MustCompile(`^r[0-9]+\.[0-9]+$`)
	cases := []struct {
		name, session string
		kick          bool
		widths        []string
		calls         string
		sessions      []string
	}{
		{"every session", "", false, nil, "list-sessions display-message display-message source-file", []string{"$1", "$3"}},
		{"a kick", "$3", true, nil, "display-message source-file display-message source-file", []string{"$3"}},
		{"a kick, a label coming during the sweep", "$3", true, []string{"6", "12"}, "display-message source-file display-message source-file", []string{"$3"}},
		{"a kick to a session gone", "$9", true, nil, "display-message", nil},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			g := glowTmux{widths: c.widths}
			var slept []time.Duration
			planGlow(&g, c.session, c.kick, rand.New(rand.NewPCG(3, 4)), func(d time.Duration) { slept = append(slept, d) })
			if got := strings.Join(g.calls, " "); got != c.calls {
				t.Errorf("calls %q, want %q", got, c.calls)
			}
			for _, f := range g.files {
				if _, err := os.Stat(f); !errors.Is(err, os.ErrNotExist) {
					t.Errorf("%s is left: %v", f, err)
				}
			}
			if len(c.sessions) == 0 {
				if len(g.sourced) != 0 || len(slept) != 0 {
					t.Errorf("sourced %q, slept %v", g.sourced, slept)
				}
				return
			}
			lines := strings.Split(strings.TrimSpace(g.sourced[0]), "\n")
			if len(lines) != 2*len(c.sessions) {
				t.Fatalf("set %d lines, want a plan and a token for each of %v: %q", len(lines), c.sessions, g.sourced[0])
			}
			var token string
			var frames []string
			for i, id := range c.sessions {
				plan, tok := lines[2*i], lines[2*i+1]
				if !strings.HasPrefix(plan, "set-option -t '"+id+"' @glow_plan '#{A:") || !strings.HasSuffix(plan, "}'") {
					t.Fatalf("plan line %q", plan[:min(len(plan), 60)])
				}
				tokPrefix := "set-option -t '" + id + "' @glow_token "
				if !strings.HasPrefix(tok, tokPrefix) || (token != "" && tok != tokPrefix+token) {
					t.Fatalf("token line %q, the run's token %q", tok, token)
				}
				token = strings.TrimPrefix(tok, tokPrefix)
				frames = glowFrames(t, plan)
				if len(frames) != glowSteps {
					t.Errorf("%s: %d frames, want %d", id, len(frames), glowSteps)
				}
				swept := 0
				for _, f := range frames {
					switch {
					case sweeping.MatchString(f):
						swept++
					case !still.MatchString(f):
						t.Fatalf("%s: frame %q", id, f)
					}
				}
				if c.kick && swept != 4 || !c.kick && swept != 0 {
					t.Errorf("%s: %d frames of a sweep", id, swept)
				}
				if !slices.ContainsFunc(frames, func(f string) bool { return strings.Contains(f, "q.q") }) {
					t.Errorf("%s: no pulse up to all the light", id)
				}
			}
			if !c.kick {
				if len(g.sourced) != 1 || len(slept) != 0 {
					t.Errorf("sourced %d files, slept %v", len(g.sourced), slept)
				}
				return
			}
			if want := []time.Duration{4*100*time.Millisecond + glowSettle}; !slices.Equal(slept, want) {
				t.Errorf("slept %v, want %v: the sweep's four frames, then the margin", slept, want)
			}
			settled := strings.TrimSpace(g.sourced[1])
			prefix := "if-shell -F -t '$3' '#{==:#{@glow_token}," + token + "}' { set-option -t '$3' @glow_plan '#{A:"
			if strings.Contains(settled, "\n") || !strings.HasPrefix(settled, prefix) || !strings.HasSuffix(settled, "}' }") {
				t.Fatalf("settled %q", settled[:min(len(settled), 120)])
			}
			after := glowFrames(t, settled)
			wider := false
			for i, f := range frames {
				if sweeping.MatchString(f) {
					f = "0"
				}
				if c.widths == nil && after[i] != f {
					t.Fatalf("settled frame %d is %q, the kick's %q", i, after[i], frames[i])
				}
				if (after[i] == "0") != (f == "0") {
					t.Fatalf("settled frame %d is %q, the kick's %q: another pulse", i, after[i], frames[i])
				}
				if _, right, ok := strings.Cut(after[i], "."); ok && len(right) > 3 {
					wider = true
				}
			}
			if wider != (c.widths != nil) {
				t.Errorf("the settled pulses for a wider part: %v", wider)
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
