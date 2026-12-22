package main

import (
	"os"
	"path/filepath"
	"testing"
)

// The names tmux-tools runs by, as the store lays them out: its package's
// bin holds the file and tmux-stack, a link to it (default.nix), and the
// tmux wrapper's helpers link to that bin's entries.
func TestResolved(t *testing.T) {
	dir, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	pkg, helpers := filepath.Join(dir, "pkg", "bin"), filepath.Join(dir, "helpers", "bin")
	for _, d := range []string{pkg, helpers} {
		if err := os.MkdirAll(d, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	tools, stack := filepath.Join(pkg, "tmux-tools"), filepath.Join(pkg, "tmux-stack")
	if err := os.WriteFile(tools, nil, 0o755); err != nil {
		t.Fatal(err)
	}
	links := []struct{ link, to string }{
		{stack, "tmux-tools"},
		{filepath.Join(helpers, "tmux-stack"), stack},
		{filepath.Join(helpers, "tmux-tools"), tools},
	}
	for _, l := range links {
		if err := os.Symlink(l.to, l.link); err != nil {
			t.Fatal(err)
		}
	}

	cases := []struct {
		name, path, want string
	}{
		{"the file itself", tools, tools},
		{"tmux-stack beside it", stack, tools},
		{"tmux-stack through the helpers", filepath.Join(helpers, "tmux-stack"), tools},
		{"tmux-tools through the helpers", filepath.Join(helpers, "tmux-tools"), tools},
		{"a path that is gone", filepath.Join(dir, "gone"), filepath.Join(dir, "gone")},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			if got := resolved(c.path); got != c.want {
				t.Errorf("resolved(%q) = %q, want %q", c.path, got, c.want)
			}
		})
	}

	// A stack made through tmux-stack, as claude.bash makes one, starts a
	// header that runs tmux-tools, which takes stack for its tool: run as
	// tmux-stack, it would take stack for the step and end at once.
	t.Run("a header made through tmux-stack", func(t *testing.T) {
		got := headerCommand(resolved(filepath.Join(helpers, "tmux-stack")))
		if want := "exec '" + tools + "' stack header"; got != want {
			t.Errorf("header command %q, want %q", got, want)
		}
	})
}
