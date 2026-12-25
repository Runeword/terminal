package main

import (
	"errors"
	"strings"
	"testing"
)

// logTreeGit answers for two commits, git log's order not the one they are
// asked in: c2 (it's), then c1 (d/y, d/e/x), whose subject holds a 0x1f and an
// option after it. The rows are 0 c2, 1 it's, 2 c1, 3 d/, 4 d/e/, 5 d/e/x,
// 6 d/y.
func logTreeGit() func(args ...string) (string, error) {
	const files = "diff-tree --root --no-commit-id --name-only --diff-merges=first-parent -r -z --end-of-options "
	return fakeGit(map[string]string{
		"log --no-walk --no-color --no-show-signature --format=%h%x00%s --end-of-options c1 c2 --": "c2\x00two\nc1\x00one\x1f--output=x\x1b[31m\n",
		files + "c1": "d/y\x00d/e/x\x00",
		files + "c2": "it's\x00",
	})
}

// TestLogTree writes the rows fzf reads: each commit's own, its subject's
// control characters made spaces, then its files' tree, every row with its
// commit's hash.
func TestLogTree(t *testing.T) {
	var b strings.Builder
	if err := runLogTree("log-tree", []string{"c1", "c2"}, logTreeGit(), nil, &b); err != nil {
		t.Fatal(err)
	}
	line := func(s string) string { return treeLineColor + s + colorReset }
	dir := func(s string) string { return treeDirColor + s + colorReset }
	want := strings.Join([]string{
		commitDot + " c2 two\x1fc2\x1f",
		"it's\x1fc2\x1fit's",
		commitDot + " c1 one --output=x [31m\x1fc1\x1f",
		dir("d/") + "\x1fc1\x1fd/",
		line("├╴") + dir("e/") + "\x1fc1\x1fd/e/",
		line("│ └╴") + "x\x1fc1\x1fd/e/x",
		line("└╴") + "y\x1fc1\x1fd/y",
	}, "\x00") + "\x00"
	if b.String() != want {
		t.Errorf("log-tree =\n%q\nwant\n%q", b.String(), want)
	}

	b.Reset()
	if err := runLogTree("log-tree", []string{"--count", "c1", "c2"}, logTreeGit(), nil, &b); err != nil || b.String() != "3\n" {
		t.Errorf("log-tree --count = %q, %v, want the 3 files", b.String(), err)
	}
}

// TestLogTreeQuote maps the picked rows' indices to the file Neovim's own gl
// starts on.
func TestLogTreeQuote(t *testing.T) {
	const all = " GL_COMMITS='c2 c1' GL_PATH="
	tests := []struct{ name, in, want string }{
		{"a file of the first commit", "1\x00", "GL_COMMIT=c2" + all + `'it'\''s'` + "\n"},
		{"a file of the second", "5\x00", "GL_COMMIT=c1" + all + "'d/e/x'\n"},
		{"the last row", "6\x00", "GL_COMMIT=c1" + all + "'d/y'\n"},
		{"of two in a commit, the first picked", "6\x005\x00", "GL_COMMIT=c1" + all + "'d/y'\n"},
		{"of two commits, the first listed", "6\x001\x00", "GL_COMMIT=c2" + all + `'it'\''s'` + "\n"},
		{"past a directory", "3\x005\x00", "GL_COMMIT=c1" + all + "'d/e/x'\n"},
		{"no final NUL", "1", "GL_COMMIT=c2" + all + `'it'\''s'` + "\n"},
		{"a commit's row is no pick", "0\x002\x00", ""},
		{"nor is a directory's", "3\x004\x00", ""},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			var b strings.Builder
			if err := runLogTree("log-tree-quote", []string{"c1", "c2"}, logTreeGit(), strings.NewReader(tt.in), &b); err != nil {
				t.Fatal(err)
			}
			if b.String() != tt.want {
				t.Errorf("log-tree-quote <%q = %q, want %q", tt.in, b.String(), tt.want)
			}
		})
	}

	t.Run("nothing picked lists nothing", func(t *testing.T) {
		git := func(args ...string) (string, error) {
			t.Errorf("git %q ran, want no call", args)
			return "", nil
		}
		var b strings.Builder
		if err := runLogTree("log-tree-quote", []string{"c1", "c2"}, git, strings.NewReader(""), &b); err != nil || b.String() != "" {
			t.Errorf("log-tree-quote of nothing = %q, %v, want nothing", b.String(), err)
		}
	})
}

// TestLogTreeErrors writes nothing for a bad call or when git fails.
func TestLogTreeErrors(t *testing.T) {
	gone := errors.New("exit status 128")
	failing := func(args ...string) (string, error) { return "", gone }
	noFiles := func(args ...string) (string, error) {
		if args[0] == "log" {
			return "c1\x00one\n", nil
		}
		return "", gone
	}
	tests := []struct {
		name string
		cmd  string
		args []string
		git  func(args ...string) (string, error)
		in   string
		want error // the error it wraps, if any
	}{
		{"no commit", "log-tree", nil, logTreeGit(), "", nil},
		{"no commit to count", "log-tree", []string{"--count"}, logTreeGit(), "", nil},
		{"no commit to quote", "log-tree-quote", nil, logTreeGit(), "1\x00", nil},
		{"a row past the last", "log-tree-quote", []string{"c1", "c2"}, logTreeGit(), "7\x00", nil},
		{"a row before the first", "log-tree-quote", []string{"c1", "c2"}, logTreeGit(), "-1\x00", nil},
		{"not a row's index", "log-tree-quote", []string{"c1", "c2"}, logTreeGit(), "x\x00", nil},
		{"git log fails", "log-tree", []string{"c1", "c2"}, failing, "", gone},
		{"a commit's files can't be listed", "log-tree", []string{"c1"}, noFiles, "", gone},
		{"git log prints no commit", "log-tree", []string{"c9"}, logTreeGit(), "", nil},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			var b strings.Builder
			err := runLogTree(tt.cmd, tt.args, tt.git, strings.NewReader(tt.in), &b)
			if err == nil || b.String() != "" {
				t.Errorf("%s %q <%q = %q, %v, want an error and no output", tt.cmd, tt.args, tt.in, b.String(), err)
			}
			if tt.want != nil && !errors.Is(err, tt.want) {
				t.Errorf("error = %v, want %v", err, tt.want)
			}
		})
	}
}
