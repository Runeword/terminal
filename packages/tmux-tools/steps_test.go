package main

import (
	"errors"
	"fmt"
	"os"
	"reflect"
	"sort"
	"strings"
	"testing"
)

// readArchive reads a txtar archive, the format golang.org/x/tools/txtar
// reads, which the standard library lacks: a comment, then files, each a line
// "-- <name> --" followed by its content.
func readArchive(t *testing.T, path string) map[string]string {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	files := map[string]string{}
	name := ""
	for _, line := range strings.SplitAfter(string(b), "\n") {
		header := strings.TrimSuffix(line, "\n")
		if n, ok := strings.CutPrefix(header, "-- "); ok && strings.HasSuffix(n, " --") {
			name = strings.TrimSuffix(n, " --")
			files[name] = ""
			continue
		}
		if name != "" {
			files[name] += line
		}
	}
	return files
}

// fakeTmux plays tmux for a step, as the stand-in tmux that recorded
// stack.sh's calls into testdata/steps.txtar did: it serves a case's snapshot
// for each look (snapshot.<n> for the n-th, when the case has one, and fails
// with none) and %99 for a new pane, and records each call, its arguments
// each followed by a tab, a line a call.
type fakeTmux struct {
	files map[string]string // the archive's files
	name  string            // the case's, which its files start with
	looks int
	calls strings.Builder
}

func (f *fakeTmux) run(args []string) (string, error) {
	for _, a := range args {
		f.calls.WriteString(a)
		f.calls.WriteByte('\t')
	}
	f.calls.WriteString("\n")
	joined := " " + strings.Join(args, " ") + " "
	switch {
	case strings.Contains(joined, " list-panes -a -F P|"):
		f.looks++
		for _, name := range []string{fmt.Sprintf("snapshot.%d", f.looks), "snapshot"} {
			if s, ok := f.files[f.name+"/"+name]; ok {
				return s, nil
			}
		}
		return "", errors.New("exit status 1")
	case strings.Contains(joined, " new-window ") && strings.Contains(joined, " -P "):
		return "%99\n", nil
	}
	return "", nil
}

// TestStepsMakeStackShCalls runs each step of testdata/steps.txtar against
// the snapshot stack.sh was run against, and wants the tmux calls stack.sh
// made, its header command written HEADER.
func TestStepsMakeStackShCalls(t *testing.T) {
	files := readArchive(t, "testdata/steps.txtar")
	var names []string
	for file := range files {
		if name, ok := strings.CutSuffix(file, "/args"); ok {
			names = append(names, name)
		}
	}
	if len(names) == 0 {
		t.Fatal("no step cases")
	}
	sort.Strings(names)
	for _, name := range names {
		t.Run(name, func(t *testing.T) {
			args := strings.Split(strings.TrimSuffix(files[name+"/args"], "\n"), "\t")
			want, ok := files[name+"/calls"]
			if !ok {
				t.Fatal("no calls")
			}
			f := &fakeTmux{files: files, name: name}
			s := &stepper{tmux: f, header: "HEADER"}
			s.step(args[0], args[1:])
			if got := f.calls.String(); got != want {
				t.Errorf("calls:\n%s\nwant:\n%s", got, want)
			}
		})
	}
}

func TestColumn(t *testing.T) {
	l := parseLook(strings.Join([]string{
		"S|||0|40|9|0|0|@1|$1|1",
		"P|%3|0|@1|20|0|40|0|||",
		"P|%1|0|@1|0|0|40|0|||",
		"P|%4|0|@1|0|41|39|0|||",
		"P|%2|0|@1|10|0|40|0|||",
		"P|%6|0|@1|5|0|40|1|||",
		"P|%7|0|@1|25|0|40|0|%8||",
		"P|%9|0|@2|0|0|40|0|||",
	}, "\n"))
	want := []string{"%1", "%2", "%3"}
	if got := column(l); !reflect.DeepEqual(got, want) {
		t.Errorf("column = %v, want %v: the window's panes as wide as the pane that start where it does, from the top, not floating or stacked", got, want)
	}
}

func TestParseLook(t *testing.T) {
	l := parseLook("S|%5|%1 %2|3|80|16|1|0|@1|$2|4\nP|%5|0|@1|0|3|80|0||%1 %2|%2\nP|%1|1|@9|0|0|80|0|%5||\n")
	switch {
	case l.head != "%5" || l.members != "%1 %2" || l.left != "3" || l.width != "80" || l.height != 16:
		t.Errorf("pane fields: %+v", l)
	case !l.floating || l.zoomed || l.window != "@1" || l.session != "$2" || l.index != "4":
		t.Errorf("pane flags and window: %+v", l)
	case len(l.rows) != 2 || !l.alive["%5"] || !l.alive["%1"] || l.alive["%2"]:
		t.Errorf("rows and the panes alive: %+v", l)
	case !l.stacksUp:
		t.Errorf("a pane waits in the stacks session, but stacksUp is false")
	}
	if r, ok := l.row("%5"); !ok || r.members != "%1 %2" || r.open != "%2" {
		t.Errorf("row(%%5) = %+v, %v", r, ok)
	}
	if gone := parseLook(""); gone.window != "" || len(gone.rows) != 0 {
		t.Errorf("a failed look should read as a pane gone: %+v", gone)
	}
}

func TestInsertAfter(t *testing.T) {
	tests := []struct {
		members []string
		open    string
		want    []string
	}{
		{[]string{"%1", "%2", "%3"}, "%2", []string{"%1", "%2", "%99", "%3"}},
		{[]string{"%1", "%2"}, "%2", []string{"%1", "%2", "%99"}},
		{[]string{"%1", "%2"}, "%7", []string{"%1", "%2"}},
		{nil, "%1", []string{}},
	}
	for _, tt := range tests {
		if got := insertAfter(tt.members, tt.open, "%99"); !reflect.DeepEqual(got, tt.want) {
			t.Errorf("insertAfter(%v, %s) = %v, want %v", tt.members, tt.open, got, tt.want)
		}
	}
}

func TestSyncPlan(t *testing.T) {
	alive := func(ids ...string) map[string]bool {
		m := map[string]bool{}
		for _, id := range ids {
			m[id] = true
		}
		return m
	}
	tests := []struct {
		name         string
		members      []string
		open         string
		alive        map[string]bool
		kept         []string
		next, before string
		gone         bool
	}{
		{"in line", []string{"%1", "%2", "%3"}, "%2", alive("%1", "%2", "%3"), []string{"%1", "%2", "%3"}, "%3", "%2", false},
		{"open gone: the next", []string{"%1", "%2", "%3"}, "%2", alive("%1", "%3"), []string{"%1", "%3"}, "%3", "%1", true},
		{"last open gone: the one before", []string{"%1", "%2", "%3"}, "%3", alive("%1", "%2"), []string{"%1", "%2"}, "", "%2", true},
		{"a folded pane gone", []string{"%1", "%2", "%3"}, "%1", alive("%1", "%3"), []string{"%1", "%3"}, "%3", "%1", false},
		{"down to one", []string{"%1", "%2"}, "%2", alive("%1"), []string{"%1"}, "", "%1", true},
	}
	for _, tt := range tests {
		kept, next, before, gone := syncPlan(tt.members, tt.open, tt.alive)
		if !reflect.DeepEqual(kept, tt.kept) || next != tt.next || before != tt.before || gone != tt.gone {
			t.Errorf("%s: syncPlan = %v %q %q %v, want %v %q %q %v", tt.name, kept, next, before, gone, tt.kept, tt.next, tt.before, tt.gone)
		}
	}
}

func TestHeaderCommand(t *testing.T) {
	if got, want := headerCommand("/nix/store/x-tmux-tools/bin/tmux-tools"), "exec '/nix/store/x-tmux-tools/bin/tmux-tools' stack header"; got != want {
		t.Errorf("headerCommand = %q, want %q", got, want)
	}
}
