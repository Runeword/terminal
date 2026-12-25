package main

import (
	"math/rand/v2"
	"os"
	"regexp"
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

// The settings as tmux expands glowInputs, each missing or out of range one
// as it is by default.
func TestReadGlowSettings(t *testing.T) {
	defaults := glowSettings{way: "any", speedMin: 5, speedMax: 40, gapMin: 25, gapMax: 55, width: 10}
	cases := []struct {
		name, line string
		want       glowSettings
	}{
		{"all set", "out 10 20 30 40 7\n", glowSettings{way: "out", speedMin: 10, speedMax: 20, gapMin: 30, gapMax: 40, width: 7}},
		{"any way", "any 5 40 25 55 12", glowSettings{way: "any", speedMin: 5, speedMax: 40, gapMin: 25, gapMax: 55, width: 12}},
		{"an unknown way", "up 5 40 25 55 12", glowSettings{way: "any", speedMin: 5, speedMax: 40, gapMin: 25, gapMax: 55, width: 12}},
		{"speeds the wrong way round", "right 40 5 25 55 12", glowSettings{way: "right", speedMin: 5, speedMax: 40, gapMin: 25, gapMax: 55, width: 12}},
		{"no gap", "right 5 40 0 0 12", glowSettings{way: "right", speedMin: 5, speedMax: 40, gapMin: 25, gapMax: 55, width: 12}},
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

// A sweep too slow to cross the part before the next one starts goes as fast
// as it needs to, no faster.
func TestGlowFit(t *testing.T) {
	cases := []struct {
		name               string
		rate, width, steps int
	}{
		{"fast enough already", 40, 6, 38},
		{"slow on a long part", 5, 30, 38},
		{"slow on a short gap", 5, 6, 10},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			got := glowFit(c.rate, c.width, c.steps)
			if got < c.rate || glowSweep(c.width, got) > c.steps {
				t.Fatalf("glowFit(%d, %d, %d) = %d, which takes %d steps", c.rate, c.width, c.steps, got, glowSweep(c.width, got))
			}
			if got > c.rate && glowSweep(c.width, got-1) <= c.steps {
				t.Errorf("glowFit(%d, %d, %d) = %d, but %d is fast enough", c.rate, c.width, c.steps, got, got-1)
			}
		})
	}
}

// The sweeps of a plan, whatever the draw: each gapMin to gapMax steps after
// the one before, up to round the clock, its way the setting's, its speed in
// range unless it is too slow to cross the part in its gap, and a kick's
// first one now, its light on the part from its first step.
func TestGlowSweeps(t *testing.T) {
	settings := []glowSettings{
		{way: "any", speedMin: 5, speedMax: 40, gapMin: 25, gapMax: 55, width: 10},
		{way: "out", speedMin: 20, speedMax: 20, gapMin: 35, gapMax: 35, width: 6},
		{way: "left", speedMin: 5, speedMax: 5, gapMin: 25, gapMax: 30, width: 40},
	}
	for _, s := range settings {
		for seed := range uint64(20) {
			for _, kick := range []bool{false, true} {
				now := int(seed * 299 % glowSteps)
				sweeps := glowSweeps(now, s, kick, rand.New(rand.NewPCG(seed, 7)))
				first := sweeps[0]
				if kick && (first.start != now || glowEntry(first.way, first.lead, first.rate)[1] == '0') {
					t.Errorf("%+v seed %d: a kick's first sweep %+v starts at %d or without its light, now %d", s, seed, first, first.start, now)
				}
				if !kick && (first.start < now || first.start > now+s.gapMax || first.lead != 0) {
					t.Errorf("%+v seed %d: the first sweep %+v, now %d", s, seed, first, now)
				}
				for i, sw := range sweeps {
					if sw.gap < s.gapMin || sw.gap > s.gapMax {
						t.Errorf("%+v seed %d: sweep %d's gap %d", s, seed, i, sw.gap)
					}
					if i > 0 && sw.start != sweeps[i-1].start+sweeps[i-1].gap {
						t.Errorf("%+v seed %d: sweep %d starts at %d, the one before at %d, %d before", s, seed, i, sw.start, sweeps[i-1].start, sweeps[i-1].gap)
					}
					if s.way != "any" && sw.way != s.way[0] {
						t.Errorf("%+v seed %d: sweep %d goes %c", s, seed, i, sw.way)
					}
					if sw.rate < s.speedMin || (sw.rate > s.speedMax && glowSweep(s.width, sw.rate-1) <= sw.gap) {
						t.Errorf("%+v seed %d: sweep %d at %d cells a second", s, seed, i, sw.rate)
					}
					if glowSweep(s.width, sw.rate) > sw.gap {
						t.Errorf("%+v seed %d: sweep %d, %d steps long, outlasts its gap of %d", s, seed, i, glowSweep(s.width, sw.rate), sw.gap)
					}
				}
				last := sweeps[len(sweeps)-1]
				if last.start >= now+glowSteps || last.start+last.gap < now+glowSteps {
					t.Errorf("%+v seed %d: the sweeps end at %d, now %d", s, seed, last.start+last.gap, now)
				}
			}
		}
	}

	// Any way: all four come, at speeds that vary.
	ways, rates := map[byte]bool{}, map[int]bool{}
	for _, sw := range glowSweeps(0, settings[0], false, rand.New(rand.NewPCG(1, 2))) {
		ways[sw.way], rates[sw.rate] = true, true
	}
	if len(ways) != 4 || len(rates) < 10 {
		t.Errorf("any way, 5 to 40 cells a second: ways %v, %d speeds", ways, len(rates))
	}
}

// The plan: an entry a step, by the clock's step, round from now; "-" before
// the first sweep, then each step of a sweep until the next one starts.
func TestGlowPlan(t *testing.T) {
	now := 5990
	sweeps := []sweep{
		{start: 5995, gap: 10, rate: 20, way: 'r'},
		{start: 6005, gap: 6000, rate: 10, way: 'l', lead: 1},
	}
	plan := glowPlan(now, sweeps)
	if len(plan) != glowSteps {
		t.Fatalf("%d entries, want %d", len(plan), glowSteps)
	}
	want := map[int]string{
		5990: "-",
		5994: "-",
		5995: "r0.1",
		5996: "r2.2",
		4:    "r18.2",
		5:    "l1.1",
		6:    "l2.1",
		5989: "l5985.1",
	}
	for step, entry := range want {
		if plan[step] != entry {
			t.Errorf("plan[%d] = %q, want %q", step, plan[step], entry)
		}
	}
	valid := regexp.MustCompile(`^(-|[rloi][0-9]+\.[0-9]+)$`)
	for i, e := range plan {
		if !valid.MatchString(e) {
			t.Fatalf("plan[%d] = %q", i, e)
		}
	}
}

// glowTmux plays tmux for planGlow: it lists sessions 1, stacks and work,
// expands glowInputs, and keeps what each source-file it runs sets.
type glowTmux struct {
	calls []string
	set   string
}

func (g *glowTmux) run(args []string) (string, error) {
	g.calls = append(g.calls, args[0])
	switch args[0] {
	case "list-sessions":
		return "$1 1\n$2 stacks\n$3 work\n", nil
	case "display-message":
		return "right 20 20 35 35 6\n", nil
	case "source-file":
		b, err := os.ReadFile(args[1])
		g.set += string(b)
		return "", err
	}
	return "", nil
}

// planGlow sets the plan of each session but stacks, or of the one it is
// given, in one source-file, the file gone once tmux read it.
func TestPlanGlow(t *testing.T) {
	cases := []struct {
		name, session string
		kick          bool
		calls         string
		sessions      []string
	}{
		{"every session", "", false, "list-sessions display-message display-message source-file", []string{"$1", "$3"}},
		{"a kick", "$3", true, "display-message source-file", []string{"$3"}},
	}
	entry := regexp.MustCompile(`^(-|r[0-9]+\.[0-9]+)$`)
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			var g glowTmux
			planGlow(&g, c.session, c.kick, rand.New(rand.NewPCG(3, 4)))
			if got := strings.Join(g.calls, " "); got != c.calls {
				t.Errorf("calls %q, want %q", got, c.calls)
			}
			lines := strings.Split(strings.TrimSpace(g.set), "\n")
			if len(lines) != len(c.sessions) {
				t.Fatalf("set %d plans, want %d: %q", len(lines), len(c.sessions), g.set)
			}
			for i, line := range lines {
				prefix := "set-option -t '" + c.sessions[i] + "' @glow_plan '#{A:"
				if !strings.HasPrefix(line, prefix) || !strings.HasSuffix(line, "}'") {
					t.Fatalf("plan line %q", line[:min(len(line), 60)])
				}
				frames := strings.Split(strings.TrimSuffix(strings.TrimPrefix(line, prefix), "}'"), ",")
				if len(frames) != glowSteps {
					t.Errorf("%s: %d frames, want %d", c.sessions[i], len(frames), glowSteps)
				}
				for _, f := range frames {
					if !entry.MatchString(f) {
						t.Fatalf("%s: frame %q", c.sessions[i], f)
					}
				}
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
