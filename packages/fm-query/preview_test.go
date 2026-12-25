package main

import (
	"bufio"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestWindowFor(t *testing.T) {
	tests := []struct {
		name          string
		height, match int
		want          window
	}{
		{"without a match, from the top", 40, 0, window{1, 38, 0}},
		{"a match in the middle", 40, 200, window{182, 219, 200}},
		{"an even one, with one line more below", 42, 200, window{181, 220, 200}},
		{"near the top, still full", 40, 5, window{1, 38, 5}},
		{"one line high", 3, 200, window{200, 200, 200}},
		{"no room below the header", 1, 200, window{200, 200, 200}},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := windowFor(tt.height, tt.match); got != tt.want {
				t.Errorf("windowFor(%d, %d) = %v, want %v", tt.height, tt.match, got, tt.want)
			}
		})
	}
}

func TestReadLines(t *testing.T) {
	long := strings.Repeat("ab", 100_000)
	tests := []struct {
		name              string
		in                string
		first, last, clip int
		want              string
	}{
		{"a range", "1\n2\n3\n4\n", 2, 3, 10, "2\n3\n"},
		{"past the end", "1\n2\n", 2, 9, 10, "2\n"},
		{"all of it past the end", "1\n2\n", 5, 9, 10, ""},
		{"nothing", "", 1, 9, 10, ""},
		{"blank lines", "\n\n", 1, 9, 10, "\n\n"},
		{"no newline at the end", "1\n2", 1, 9, 10, "1\n2\n"},
		{"a line cut by characters, not bytes", "éééé\nx\n", 1, 9, 3, "ééé\nx\n"},
		{"one as long as the cut", "abc\nx\n", 1, 9, 3, "abc\nx\n"},
		{"one longer than the buffer", long + "\nx\n", 1, 9, 4, "abab\nx\n"},
		{"one longer than the buffer, skipped", long + "\nx\n", 2, 9, 4, "x\n"},
		{"control characters, the tab kept", "a\tb\r\n\x00\x1b[31mc\x07\x7f\u009b31m\n", 1, 9, 99, "a\tb\n[31mc31m\n"},
		{"controls don't count toward the cut", "\x01\x02abc\n", 1, 9, 2, "ab\n"},
		{"bytes that aren't UTF-8", "a\xe9b\n", 1, 9, 99, "a�b\n"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got, err := readLines(bufio.NewReaderSize(strings.NewReader(tt.in), 64<<10), tt.first, tt.last, tt.clip)
			if err != nil {
				t.Fatal(err)
			}
			if got != tt.want {
				t.Errorf("readLines = %.80q, want %q", got, tt.want)
			}
		})
	}
}

func TestScriptScope(t *testing.T) {
	tests := []struct{ head, want string }{
		{"#!/bin/sh\necho\n", "source.bash"},
		{"#! /bin/zsh -f\n", "source.bash"},
		{"#!/usr/bin/env bash\n", "source.bash"},
		{"#!/usr/bin/env -S zsh -f\n", "source.bash"},
		{"#!/usr/bin/env python3.12\n", "source.python"},
		{"#!/usr/bin/nodejs", "source.js"},
		{"#\x00!/bin/sh\n", "source.bash"},
		{"#!/usr/bin/perl\n", ""},
		{"#!/usr/bin/env\n", ""},
		{"#!\n", ""},
		{"echo #!/bin/sh\n", ""},
		{"", ""},
	}
	for _, tt := range tests {
		if got := scriptScope([]byte(tt.head)); got != tt.want {
			t.Errorf("scriptScope(%q) = %q, want %q", tt.head, got, tt.want)
		}
	}
}

// TestNumber numbers a window's lines, from text that starts before it.
func TestNumber(t *testing.T) {
	const red, blue = "\033[31m", "\033[0;34m"
	num := func(color, n, line string) string { return "  " + color + n + colorReset + " " + line + "\n" }
	tests := []struct {
		name    string
		colored string
		marked  string // colored, if empty
		from    int
		win     window
		want    string
	}{
		{
			"the lines around the window left out, the match's number in reverse",
			"a\nb\nc\nd\n", "", 8,
			window{9, 10, 10},
			num(numberColor, "  9", "b") + num(matchColor, " 10", "c"),
		},
		{"three columns for the number, more when the last needs them", "a\n", "", 1000, window{1000, 1000, 0}, num(numberColor, "1000", "a")},
		{"fewer lines than the window", "a\n", "", 1, window{1, 38, 0}, num(numberColor, "  1", "a")},
		{"nothing", "", "", 1, window{1, 38, 0}, ""},
		{
			"a colour left on carried to the next line, from before the window too",
			red + "/* a\nb\nc */" + colorReset + "\nd\n", "", 1,
			window{2, 4, 0},
			num(numberColor, "  2", red+"b") + num(numberColor, "  3", red+"c */"+colorReset) + num(numberColor, "  4", "d"),
		},
		{
			"codes add up, but for one that opens with a reset",
			red + "\033[1ma\nb" + blue + "\nc\033[m\nd\n", "", 1,
			window{2, 4, 0},
			num(numberColor, "  2", red+"\033[1mb"+blue) + num(numberColor, "  3", blue+"c\033[m") + num(numberColor, "  4", "d"),
		},
		{
			"the query's marks shown and never carried",
			"a\nb\n", rev + "a\n" + unr + "b\n", 1,
			window{1, 2, 0},
			num(numberColor, "  1", rev+"a") + num(numberColor, "  2", unr+"b"),
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			marked := tt.marked
			if marked == "" {
				marked = tt.colored
			}
			if got := number(tt.colored, marked, tt.from, tt.win); got != tt.want {
				t.Errorf("number =\n%q\nwant\n%q", got, tt.want)
			}
		})
	}
}

// programs puts stand-ins on PATH, by name and shell body, and nothing else but
// what they need.
func programs(t *testing.T, bodies map[string]string) {
	t.Helper()
	bin := t.TempDir()
	for name, body := range bodies {
		if err := os.WriteFile(filepath.Join(bin, name), []byte("#!/bin/sh\n"+body+"\n"), 0o700); err != nil {
			t.Fatal(err)
		}
	}
	path := bin
	for _, dir := range filepath.SplitList(os.Getenv("PATH")) {
		if _, err := os.Stat(filepath.Join(dir, "cat")); err == nil {
			path += string(filepath.ListSeparator) + dir
			break
		}
	}
	t.Setenv("PATH", path)
}

// chdir runs the rest of the test in dir.
func chdir(t *testing.T, dir string) {
	t.Helper()
	before, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	if err := os.Chdir(dir); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if err := os.Chdir(before); err != nil {
			t.Fatal(err)
		}
	})
}

// TestPreview runs the whole preview on files, with stand-in highlighters that
// say what they were asked.
func TestPreview(t *testing.T) {
	chdir(t, t.TempDir())
	session := t.TempDir()
	t.Setenv("FM_SESSION_DIR", session)
	t.Setenv("FZF_PREVIEW_COLUMNS", "10")
	t.Setenv("FZF_PREVIEW_LINES", "5")
	write := func(name, text string) {
		t.Helper()
		if err := os.WriteFile(name, []byte(text), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	write("a.go", "one\ntwo\nthree\nfour\nfive\nsix\n")
	write("tool", "#!/bin/sh\n")
	write("n\x1b[31m\nm", "x\n")
	write("tree-sitter.json", "{}\n")
	write("-d.log", "log\n")
	write("wide", strings.Repeat("x", 50)+"\n")
	if err := os.Mkdir("folder", 0o700); err != nil {
		t.Fatal(err)
	}

	sitter := `echo "args: $*"; [ -e tree-sitter.json ] && echo GRAMMAR; cat "$(eval echo \$$#)"`
	line := func(n, s string) string { return "  " + numberColor + n + colorReset + " " + s + "\n" }
	match := func(n, s string) string { return "  " + matchColor + n + colorReset + " " + s + "\n" }

	tests := []struct {
		name              string
		bins              map[string]string
		path, line, query string
		want              string
	}{
		{
			"the window around the match, the query marked",
			map[string]string{"tree-sitter": `cat "$3"`},
			"a.go", "4", "'o", "a.go\n\n" + line("  3", "three") + match("  4", "f"+rev+"o"+unr+"ur") + line("  5", "five"),
		},
		{
			"the top of the file without a line",
			map[string]string{"tree-sitter": `cat "$3"`},
			"a.go", "", "", "a.go\n\n" + line("  1", "one") + line("  2", "two") + line("  3", "three"),
		},
		{
			"tree-sitter gets the file under its name",
			map[string]string{"tree-sitter": sitter},
			"a.go", "", "", "a.go\n\n" + line("  1", "args: highlight -q f/a.go") + line("  2", "one") + line("  3", "two"),
		},
		{
			"a script's scope, by its interpreter",
			map[string]string{"tree-sitter": sitter},
			"tool", "", "", "tool\n\n" + line("  1", "args: highlight -q --scope source.bash f/tool") + line("  2", "#!/bin/sh"),
		},
		{
			"no grammar from the previewed file",
			map[string]string{"tree-sitter": sitter},
			"tree-sitter.json", "", "", "tree-sitter.json\n\n" + line("  1", "args: highlight -q f/tree-sitter.json") + line("  2", "{}"),
		},
		{
			"bat for what tree-sitter has no grammar for",
			map[string]string{"tree-sitter": "exit 1", "bat": `echo "$*"; cat`},
			"-d.log", "", "", "-d.log\n\n" + line("  1", "--color=always --style=plain --paging=never --file-name=-d.log") + line("  2", "log"),
		},
		{"no highlighter at all", nil, "a.go", "9", "", "a.go\n\n"},
		{"plain text without one", nil, "a.go", "1", "", "a.go\n\n" + match("  1", "one") + line("  2", "two") + line("  3", "three")},
		{"a name without its control characters", nil, "n\x1b[31m\nm", "", "", "n[31mm\n\n" + line("  1", "x")},
		{"a long line cut to twice the preview's width", nil, "wide", "", "", "wide\n\n" + line("  1", strings.Repeat("x", 20))},
		{"a line that is no number", nil, "a.go", "x;y", "", "a.go\n\n" + line("  1", "one") + line("  2", "two") + line("  3", "three")},
		{"a folder, by ls", map[string]string{"ls": `echo "$*"`}, "folder", "", "", "-C --almost-all --color -q --width 10 -- folder\n"},
		{"no name, for an empty list", nil, "", "", "", ""},
		{"a file that is gone", nil, "gone", "1", "x", ""},
		{"a device", nil, "/dev/zero", "", "", ""},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			programs(t, tt.bins)
			var b strings.Builder
			if err := run([]string{"preview", tt.path, tt.line, tt.query}, nil, &b); err != nil {
				t.Fatal(err)
			}
			if b.String() != tt.want {
				t.Errorf("preview %q %q %q =\n%q\nwant\n%q", tt.path, tt.line, tt.query, b.String(), tt.want)
			}
			left, err := os.ReadDir(session)
			if err != nil || len(left) != 0 {
				t.Errorf("left %v in the session's folder, %v", left, err)
			}
		})
	}
}

// TestPreviewArgs takes a name alone, or with a line, as fzf hands them.
func TestPreviewArgs(t *testing.T) {
	programs(t, nil)
	name := filepath.Join(t.TempDir(), "f")
	if err := os.WriteFile(name, []byte("one\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	for _, args := range [][]string{{name}, {name, "1"}, {name, "1", "x"}} {
		var b strings.Builder
		if err := run(append([]string{"preview"}, args...), nil, &b); err != nil || !strings.Contains(b.String(), "one") {
			t.Errorf("preview with %d arguments = %q, %v", len(args), b.String(), err)
		}
	}
	for _, args := range [][]string{{"preview"}, {"preview", name, "1", "x", "y"}} {
		if err := run(args, nil, &strings.Builder{}); !errors.Is(err, errUsage) {
			t.Errorf("%d arguments: error = %v, want %v", len(args), err, errUsage)
		}
	}
	if err := run([]string{"preview", fmt.Sprintf("%s/none", name)}, nil, &strings.Builder{}); err != nil {
		t.Errorf("a file that can't be = %v, want nothing", err)
	}
}
