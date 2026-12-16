package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"testing"
	"time"

	fzf "github.com/junegunn/fzf/src"
)

func TestWorktreeChoice(t *testing.T) {
	tests := []struct {
		name     string
		wt       worktree
		wantLine string
		wantOK   bool
	}{
		{
			name:     "attached branch strips refs/heads and truncates sha",
			wt:       worktree{path: "/home/u/repo", head: "abcdef1234567890", branch: "refs/heads/main"},
			wantLine: "repo\tabcdef1\t[main]\t/home/u/repo\tmain",
			wantOK:   true,
		},
		{
			name:     "branch name with slash is preserved",
			wt:       worktree{path: "/home/u/repo_1", head: "0123456789", branch: "refs/heads/feat/x"},
			wantLine: "repo_1\t0123456\t[feat/x]\t/home/u/repo_1\tfeat/x",
			wantOK:   true,
		},
		{
			name:     "detached uses full sha as the preview target",
			wt:       worktree{path: "/home/u/repo_2", head: "deadbeefcafe", detached: true},
			wantLine: "repo_2\tdeadbee\t(detached)\t/home/u/repo_2\tdeadbeefcafe",
			wantOK:   true,
		},
		{
			name:     "empty branch is treated as detached",
			wt:       worktree{path: "/tmp/wt", head: "feedface"},
			wantLine: "wt\tfeedfac\t(detached)\t/tmp/wt\tfeedface",
			wantOK:   true,
		},
		{
			name:     "sha shorter than 7 chars is left intact",
			wt:       worktree{path: "/r", head: "abc", branch: "refs/heads/x"},
			wantLine: "r\tabc\t[x]\t/r\tx",
			wantOK:   true,
		},
		{
			name:   "bare worktree is skipped",
			wt:     worktree{path: "/home/u/repo.git", bare: true},
			wantOK: false,
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			line, ok := worktreeChoice(tt.wt)
			if ok != tt.wantOK {
				t.Fatalf("ok = %v, want %v", ok, tt.wantOK)
			}
			if ok && line != tt.wantLine {
				t.Errorf("line  = %q\nwant  = %q", line, tt.wantLine)
			}
		})
	}
}

// TestSwitchRows: gbs marks the branch checked out here, and once a branch is
// checked out in another worktree, names each branch's worktree in a column
// that lines the branches up after it.
func TestSwitchRows(t *testing.T) {
	tests := []struct {
		name string
		info branchInfo
		want []string
	}{
		{
			name: "no branch checked out elsewhere: no worktree column",
			info: branchInfo{
				here:      "main",
				branches:  []string{"docs", "main", "origin/feat"},
				worktrees: map[string]string{"main": "/p/r"},
				remote:    map[string]bool{"origin/feat": true},
			},
			want: []string{
				"  docs\tdocs\t\t",
				"* main\tmain\t\t/p/r",
				"  origin/feat\torigin/feat\tr\t",
			},
		},
		{
			name: "the worktree column lines the branches up",
			info: branchInfo{
				here:      "main",
				branches:  []string{"feat/x", "fix", "main", "origin/only"},
				worktrees: map[string]string{"main": "/p/r", "feat/x": "/p/r_10"},
				remote:    map[string]bool{"origin/only": true},
			},
			want: []string{
				"  r_10  feat/x\tfeat/x\t\t/p/r_10",
				"        fix\tfix\t\t",
				"* r     main\tmain\t\t/p/r",
				"        origin/only\torigin/only\tr\t",
			},
		},
		{
			name: "detached: no row marked, the worktrees still named",
			info: branchInfo{
				branches:  []string{"docs", "main"},
				worktrees: map[string]string{"main": "/p/r"},
			},
			want: []string{
				"     docs\tdocs\t\t",
				"  r  main\tmain\t\t/p/r",
			},
		},
		{
			name: "a tab in a worktree's directory shows as a space and stays in its path",
			info: branchInfo{
				here:      "main",
				branches:  []string{"feat", "main"},
				worktrees: map[string]string{"main": "/p/r", "feat": "/p/a\tb"},
			},
			want: []string{
				"  a b  feat\tfeat\t\t/p/a\tb",
				"* r    main\tmain\t\t/p/r",
			},
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := switchRows(&tt.info); !slices.Equal(got, tt.want) {
				t.Errorf("got  %q\nwant %q", got, tt.want)
			}
		})
	}
}

// TestSwitchPick runs gbs's rows through fzf with gbs's options, a --filter
// query standing in for the user's search: it matches what the rows show, the
// worktrees' names included, and not the fields hidden after it, and the row
// it picks comes back whole, to make the command: a cd into the worktree its
// branch is checked out in, else a git switch, --track for a remote-only one.
func TestSwitchPick(t *testing.T) {
	t.Setenv("FZF_DEFAULT_OPTS_FILE", "")
	t.Setenv("FZF_DEFAULT_OPTS", "")
	rows := switchRows(&branchInfo{
		here:      "main",
		branches:  []string{"feat", "fix", "main", "origin/only"},
		worktrees: map[string]string{"main": "/p/r", "feat": "/p/r_1\tx"},
		remote:    map[string]bool{"origin/only": true},
	})
	tests := []struct{ query, want string }{
		{"r_1", "builtin cd '/p/r_1\tx' "},
		{"main", "builtin cd '/p/r' "},
		{"fix", "git switch --end-of-options 'fix' "},
		{"only", "git switch --track --end-of-options 'origin/only' "},
		{"p/r", ""},
	}
	for _, tt := range tests {
		t.Run(tt.query, func(t *testing.T) {
			got, err := runFzf(rows, append(switchArgs("main", "cat"), "--exact", "--filter="+tt.query)...)
			if err != nil {
				t.Fatal(err)
			}
			if strings.Contains(got, "\n") {
				t.Fatalf("%q matches more than one row: %q", tt.query, got)
			}
			if cmd := switchCmd(got); cmd != tt.want {
				t.Errorf("picked %q: got %q, want %q", got, cmd, tt.want)
			}
		})
	}
}

// TestFetchBranchesHere runs git in a repo whose branch feat is checked out in
// a linked worktree, from that worktree: fetchBranches takes feat for the
// branch checked out here, and each branch's worktree from git, as gbs's rows
// show them.
func TestFetchBranchesHere(t *testing.T) {
	// Resolved, as git records the worktrees (macOS's temp dir is a symlink).
	dir, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("HOME", dir)
	t.Setenv("GIT_CONFIG_GLOBAL", "/dev/null")
	t.Setenv("GIT_CONFIG_SYSTEM", "/dev/null")
	for _, v := range []string{"GIT_AUTHOR_NAME", "GIT_AUTHOR_EMAIL", "GIT_COMMITTER_NAME", "GIT_COMMITTER_EMAIL"} {
		t.Setenv(v, "t")
	}
	git := func(args ...string) {
		t.Helper()
		if out, err := exec.Command("git", args...).CombinedOutput(); err != nil {
			t.Fatalf("git %s: %v\n%s", strings.Join(args, " "), err, out)
		}
	}
	repo, linked := filepath.Join(dir, "r"), filepath.Join(dir, "r_1")
	git("init", "-q", "-b", "main", repo)
	git("-C", repo, "commit", "-q", "--allow-empty", "-m", "first")
	git("-C", repo, "branch", "idle")
	git("-C", repo, "worktree", "add", "-q", "-b", "feat", linked)
	t.Chdir(linked)

	info, err := fetchBranches(false, true)
	if err != nil {
		t.Fatal(err)
	}
	if info.here != "feat" {
		t.Errorf("here = %q, want feat", info.here)
	}
	want := []string{
		"* r_1  feat\tfeat\t\t" + linked,
		"       idle\tidle\t\t",
		"  r    main\tmain\t\t" + repo,
	}
	if got := switchRows(info); !slices.Equal(got, want) {
		t.Errorf("got  %q\nwant %q", got, want)
	}
}

// TestRunFzf drives runFzf through fzf's non-interactive --filter mode: the
// lines reach fzf, the matches come back one per line, a query that matches
// nothing selects nothing, and $FZF_DEFAULT_OPTS applies as it does to the
// fzf command.
func TestRunFzf(t *testing.T) {
	lines := []string{"main", "feat/x", "origin/feat/x"}
	tests := []struct {
		name, defaults, query, want string
	}{
		{name: "matches in list order", query: "fx", want: "feat/x\norigin/feat/x"},
		{name: "no match selects nothing", query: "zzz", want: ""},
		{name: "FZF_DEFAULT_OPTS applies", defaults: "--exact", query: "fx", want: ""},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			t.Setenv("FZF_DEFAULT_OPTS_FILE", "")
			t.Setenv("FZF_DEFAULT_OPTS", tt.defaults)
			got, err := runFzf(lines, "--no-sort", "--filter="+tt.query)
			if err != nil {
				t.Fatal(err)
			}
			if got != tt.want {
				t.Errorf("got %q, want %q", got, tt.want)
			}
		})
	}
}

// TestPreviewWindow has fzf read the pickers' preview window: one it can't
// read would stop every picker with an error.
func TestPreviewWindow(t *testing.T) {
	t.Setenv("FZF_DEFAULT_OPTS_FILE", "")
	t.Setenv("FZF_DEFAULT_OPTS", "")
	if _, err := fzf.ParseOptions(true, []string{previewWindow}); err != nil {
		t.Fatal(err)
	}
}

func TestEditorCmd(t *testing.T) {
	tests := []struct {
		name  string
		cdup  string
		files []string
		want  string
	}{
		{
			name:  "a name nvim would run as +cmd comes after --",
			files: []string{"+so x.vim", ""},
			want:  "nvim -- '+so x.vim'",
		},
		{
			name:  "paths resolve from a subdirectory, quoted",
			cdup:  "../",
			files: []string{"a b", "it's"},
			want:  `nvim -- '../a b' '../it'\''s'`,
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := editorCmd("nvim", tt.cdup, tt.files); got != tt.want {
				t.Errorf("got  %s\nwant %s", got, tt.want)
			}
		})
	}
}

// TestCherryPickCmd: the picked commits come out oldest first, whatever order
// fzf returned them in, so each lands on the one it was made after.
func TestCherryPickCmd(t *testing.T) {
	commits := []string{"c3 third", "c2 second", "c1 first"} // git log order
	tests := []struct {
		name, selected, want string
	}{
		{"ctrl-a returns list order, newest first", "c3 third\nc2 second\nc1 first", "git cherry-pick 'c1' 'c2' 'c3'"},
		{"a selection made out of order", "c1 first\nc3 third", "git cherry-pick 'c1' 'c3'"},
		{"nothing picked", "", ""},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := cherryPickCmd(commits, tt.selected); got != tt.want {
				t.Errorf("got  %s\nwant %s", got, tt.want)
			}
		})
	}
}

// TestWorktreeAddCmd: a remote-only branch gets a local branch tracking it,
// not a detached checkout of the remote-tracking ref.
func TestWorktreeAddCmd(t *testing.T) {
	tests := []struct {
		name, branch, local, want string
	}{
		{"a local branch", "feat", "", "git worktree add --end-of-options '/r_1' 'feat' && builtin cd '/r_1' "},
		{
			"a remote-only branch", "origin/feat/x", "feat/x",
			"git worktree add --track -b 'feat/x' --end-of-options '/r_1' 'origin/feat/x' && builtin cd '/r_1' ",
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := worktreeAddCmd("/r_1", tt.branch, tt.local); got != tt.want {
				t.Errorf("got  %s\nwant %s", got, tt.want)
			}
		})
	}
}

// TestWorktreeRemoveCmd: the shell leaves a removed worktree first from
// anywhere inside it, not only from its top.
func TestWorktreeRemoveCmd(t *testing.T) {
	tests := []struct {
		name, cwd string
		paths     []string
		want      string
	}{
		{"from its top", "/r_1", []string{"/r_1"}, "builtin cd '/r' && git worktree remove --end-of-options '/r_1' && ls"},
		{"from a subdirectory", "/r_1/a/b", []string{"/r_2", "/r_1"}, "builtin cd '/r' && git worktree remove --end-of-options '/r_2' && git worktree remove --end-of-options '/r_1' && ls"},
		{"from a sibling that shares its prefix", "/r_10", []string{"/r_1"}, "git worktree remove --end-of-options '/r_1' && ls"},
		{"from the main worktree", "/r", []string{"/r_1"}, "git worktree remove --end-of-options '/r_1' && ls"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := worktreeRemoveCmd(tt.cwd, "/r", tt.paths); got != tt.want {
				t.Errorf("got  %s\nwant %s", got, tt.want)
			}
		})
	}
}

// TestFindRepos searches a tree with a .git at several depths, a directory
// or a file: it finds each directory holding one below the root, in tree
// order, but none inside a .git or a node_modules or through a symlink; and
// past its deadline it stops, and says so.
func TestFindRepos(t *testing.T) {
	root := t.TempDir()
	for _, dir := range []string{".git/x/.git", "a/.git", "a/sub", "a-b/.git", "b/c/.git", ".hidden/h/.git", "node_modules/n/.git"} {
		if err := os.MkdirAll(filepath.Join(root, dir), 0o700); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(filepath.Join(root, "a", "sub", ".git"), []byte("gitdir: /elsewhere\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(filepath.Join(root, "b"), filepath.Join(root, "link")); err != nil {
		t.Fatal(err)
	}
	var all []string
	for _, dir := range []string{".hidden/h", "a", "a/sub", "a-b", "b/c"} {
		all = append(all, filepath.Join(root, dir))
	}

	tests := []struct {
		name     string
		deadline time.Time
		want     []string
		cut      bool
	}{
		{"before its deadline", time.Now().Add(time.Minute), all, false},
		{"past its deadline", time.Now().Add(-time.Second), nil, true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got, cut := findRepos(root, tt.deadline)
			if !slices.Equal(got, tt.want) || cut != tt.cut {
				t.Errorf("got %q, cut %v\nwant %q, cut %v", got, cut, tt.want, tt.cut)
			}
		})
	}
}

// TestWorktreeSwitchRows: gws shows a worktree by its path relative to the
// directory it runs in when inside it, else with ~ for home, padded so that
// the commits line up, then its commit and branch, and hides the path itself
// after a tab.
func TestWorktreeSwitchRows(t *testing.T) {
	wts := []worktree{
		{path: "/h/p", head: "abcdef1234", branch: "refs/heads/main"},
		{path: "/h/p/libs/n", head: "0123456789", branch: "refs/heads/feat/x"},
		{path: "/h/p_1", head: "deadbeefcafe", detached: true},
		{path: "/srv/w", head: "feedface", branch: "refs/heads/fix"},
		{path: "/h/p/a\tb", head: "abc", branch: "refs/heads/t"},
	}
	want := []string{
		".       abcdef1  [main]\t/h/p",
		"libs/n  0123456  [feat/x]\t/h/p/libs/n",
		"~/p_1   deadbee  (detached)\t/h/p_1",
		"/srv/w  feedfac  [fix]\t/srv/w",
		"a b     abc  [t]\t/h/p/a\tb",
	}
	if got := worktreeSwitchRows(wts, "/h/p", "/h"); !slices.Equal(got, want) {
		t.Errorf("got  %q\nwant %q", got, want)
	}
}

// TestWorktreeSwitchPick runs gws's rows through fzf with gws's options, a
// --filter query standing in for the user's search: it matches what the rows
// show and not the paths hidden after it, and the row it picks makes a cd
// into its worktree, whole.
func TestWorktreeSwitchPick(t *testing.T) {
	t.Setenv("FZF_DEFAULT_OPTS_FILE", "")
	t.Setenv("FZF_DEFAULT_OPTS", "")
	rows := worktreeSwitchRows([]worktree{
		{path: "/h/p", head: "abcdef1234", branch: "refs/heads/main"},
		{path: "/h/p/libs/n", head: "0123456789", branch: "refs/heads/feat/x"},
		{path: "/h/p_1\tx", head: "deadbeefcafe", detached: true},
	}, "/h/p", "/h")
	tests := []struct{ query, want string }{
		{"libs", "builtin cd '/h/p/libs/n' "},
		{"main", "builtin cd '/h/p' "},
		{"detached", "builtin cd '/h/p_1\tx' "},
		{"/h/p", ""},
	}
	for _, tt := range tests {
		t.Run(tt.query, func(t *testing.T) {
			got, err := runFzf(rows, append(worktreeSwitchArgs("p"), "--exact", "--filter="+tt.query)...)
			if err != nil {
				t.Fatal(err)
			}
			if strings.Contains(got, "\n") {
				t.Fatalf("%q matches more than one row: %q", tt.query, got)
			}
			if cmd := worktreeSwitchCmd(got); cmd != tt.want {
				t.Errorf("picked %q: got %q, want %q", got, cmd, tt.want)
			}
		})
	}
}

// TestSwitchWorktrees runs git in a repo, outer, with a worktree beside it and
// one inside it, and in a repo nested in outer, with a worktree beside outer.
// From outer, or a directory of it, gws lists outer's worktrees, then the
// nested repo's; from the directory holding them all, in no repo, the same in
// the order its search finds them; from the nested repo, the nested repo's;
// from the worktree inside outer, outer's, that one being where it runs. Each
// comes once. The preview of the nested repo's worktree, run from outer,
// shows the nested repo's log.
func TestSwitchWorktrees(t *testing.T) {
	// Resolved, as git records the worktrees (macOS's temp dir is a symlink).
	dir, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("HOME", dir)
	t.Setenv("GIT_CONFIG_GLOBAL", "/dev/null")
	t.Setenv("GIT_CONFIG_SYSTEM", "/dev/null")
	for _, v := range []string{"GIT_AUTHOR_NAME", "GIT_AUTHOR_EMAIL", "GIT_COMMITTER_NAME", "GIT_COMMITTER_EMAIL"} {
		t.Setenv(v, "t")
	}
	git := func(args ...string) {
		t.Helper()
		if out, err := exec.Command("git", args...).CombinedOutput(); err != nil {
			t.Fatalf("git %s: %v\n%s", strings.Join(args, " "), err, out)
		}
	}
	outer, outer1 := filepath.Join(dir, "outer"), filepath.Join(dir, "outer_1")
	inside, libs := filepath.Join(outer, ".wt", "in"), filepath.Join(outer, "libs")
	nested, nested1 := filepath.Join(libs, "nested"), filepath.Join(dir, "nested_1")
	git("init", "-q", "-b", "main", outer)
	git("-C", outer, "commit", "-q", "--allow-empty", "-m", "outer's start")
	git("-C", outer, "worktree", "add", "-q", "-b", "feat", outer1)
	git("-C", outer, "worktree", "add", "-q", "-b", "in", inside)
	git("init", "-q", "-b", "main", nested)
	git("-C", nested, "commit", "-q", "--allow-empty", "-m", "nested's start")
	git("-C", nested, "worktree", "add", "-q", "--detach", nested1)

	tests := []struct {
		name, root string
		want       []string
		here       int
	}{
		{"from outer", outer, []string{outer, inside, outer1, nested, nested1}, 0},
		{"from a directory of outer", libs, []string{outer, inside, outer1, nested, nested1}, 0},
		{"from no repo", dir, []string{nested, nested1, outer, inside, outer1}, -1},
		{"from the nested repo", nested, []string{nested, nested1}, 0},
		{"from the worktree inside outer", inside, []string{outer, inside, outer1}, 1},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			wts, here, cut := switchWorktrees(tt.root, time.Now().Add(time.Minute))
			got := make([]string, len(wts))
			for i, wt := range wts {
				got[i] = wt.path
			}
			if !slices.Equal(got, tt.want) || here != tt.here || cut {
				t.Errorf("got %q, here %d, cut %v\nwant %q, here %d, not cut", got, here, cut, tt.want, tt.here)
			}
		})
	}

	t.Run("the nested repo's worktree's preview, from outer", func(t *testing.T) {
		t.Chdir(outer)
		wts, _, _ := switchWorktrees(outer, time.Now().Add(time.Minute))
		rows := worktreeSwitchRows(wts, outer, dir)
		cmd := fzfExpand(worktreeSwitchPreview, rows[len(rows)-1])
		out, err := exec.Command("sh", "-c", cmd).CombinedOutput()
		if err != nil || !strings.Contains(string(out), "nested's start") || strings.Contains(string(out), "outer's start") {
			t.Errorf("%s: %v\n%s\nwant the nested repo's log alone", cmd, err, out)
		}
	})
}

// TestStashApplyCmd stashes f.txt's first line, then runs the command gsy
// prints from a subdirectory: it applies the line to the file as stashed from,
// and refuses a file edited since, keeping the edit (git restore --source
// replaced the file with the stash's copy). Each case leaves f.txt a second
// newer than the index has it, so apply's stat check can't settle either one.
func TestStashApplyCmd(t *testing.T) {
	repo := t.TempDir()
	t.Setenv("HOME", repo)
	t.Setenv("GIT_CONFIG_GLOBAL", "/dev/null")
	t.Setenv("GIT_CONFIG_SYSTEM", "/dev/null")
	for _, v := range []string{"GIT_AUTHOR_NAME", "GIT_AUTHOR_EMAIL", "GIT_COMMITTER_NAME", "GIT_COMMITTER_EMAIL"} {
		t.Setenv(v, "t")
	}
	cwd, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chdir(cwd) })
	if err := os.Chdir(repo); err != nil {
		t.Fatal(err)
	}
	git := func(t *testing.T, args ...string) string {
		t.Helper()
		out, err := exec.Command("git", args...).CombinedOutput()
		if err != nil {
			t.Fatalf("git %s: %v\n%s", strings.Join(args, " "), err, out)
		}
		return strings.TrimSpace(string(out))
	}
	writeF := func(t *testing.T, s string) {
		t.Helper()
		if err := os.WriteFile("f.txt", []byte(s), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	const base = "a\nb\nc\nd\ne\nf\ng\n"
	git(t, "init", "-q")
	writeF(t, base)
	git(t, "add", "f.txt")
	git(t, "commit", "-qm", "base")
	writeF(t, "A\nb\nc\nd\ne\nf\ng\n")
	git(t, "stash", "-q")
	cmd := stashApplyCmd(git(t, "rev-parse", "stash@{0}"), "../", []string{"f.txt"})
	if err := os.Mkdir("sub", 0o700); err != nil {
		t.Fatal(err)
	}

	tests := []struct {
		name, before, want string
		fails              bool
	}{
		{name: "applies to the file as stashed from", before: base, want: "A\nb\nc\nd\ne\nf\ng\n"},
		{name: "keeps an edit made since", before: "a\nb\nc\nd\ne\nf\nG\n", want: "a\nb\nc\nd\ne\nf\nG\n", fails: true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			git(t, "reset", "-q", "--hard")
			writeF(t, tt.before)
			later := time.Now().Add(2 * time.Second)
			if err := os.Chtimes("f.txt", later, later); err != nil {
				t.Fatal(err)
			}
			sh := exec.Command("sh", "-c", cmd)
			sh.Dir = "sub"
			out, err := sh.CombinedOutput()
			t.Logf("%s\n%s", cmd, out)
			if (err != nil) != tt.fails {
				t.Errorf("command error = %v, want failure %v", err, tt.fails)
			}
			if got, _ := os.ReadFile("f.txt"); string(got) != tt.want {
				t.Errorf("f.txt = %q, want %q", got, tt.want)
			}
		})
	}
}

// TestRevisionsAreNotPaths runs git-branches' git commands on the branch docs
// from the root of a repo where docs is a directory too: git refuses a name
// that is both a revision and a path in the cwd as ambiguous, unless -- ends
// the revisions.
func TestRevisionsAreNotPaths(t *testing.T) {
	docsRepo(t)

	t.Run("gcp's commits", func(t *testing.T) {
		got, err := branchCommits("docs")
		if err != nil || len(got) != 1 || !strings.HasSuffix(got[0], " add the guide") {
			t.Errorf("got %q, %v; want the guide's commit alone", got, err)
		}
	})
	t.Run("gdb's files", func(t *testing.T) {
		if got, err := diffFiles("docs", "main"); err != nil || !slices.Equal(got, []string{"docs/guide.md"}) {
			t.Errorf("got %q, %v; want docs/guide.md", got, err)
		}
	})

	previews := []struct{ name, preview, row, want string }{
		{"gcp's and gdb's branches", logPreview, "docs", "add the guide"},
		{"gbs", previewOf(t, switchArgs("main", "cat")), "  docs\tdocs\t\t", "how to begin"},
	}
	for _, tt := range previews {
		t.Run(tt.name+" preview", func(t *testing.T) {
			cmd := fzfExpand(tt.preview, tt.row)
			out, err := exec.Command("sh", "-c", cmd).CombinedOutput()
			if err != nil || !strings.Contains(string(out), tt.want) {
				t.Errorf("%s: %v\n%s\nwant %q in it", cmd, err, out, tt.want)
			}
		})
	}
}

// docsRepo makes a repo whose main holds docs/index.md and whose branch docs
// adds docs/guide.md, and makes its root the cwd.
func docsRepo(t *testing.T) string {
	t.Helper()
	repo := t.TempDir()
	t.Setenv("HOME", repo)
	t.Setenv("GIT_CONFIG_GLOBAL", "/dev/null")
	t.Setenv("GIT_CONFIG_SYSTEM", "/dev/null")
	for _, v := range []string{"GIT_AUTHOR_NAME", "GIT_AUTHOR_EMAIL", "GIT_COMMITTER_NAME", "GIT_COMMITTER_EMAIL"} {
		t.Setenv(v, "t")
	}
	t.Chdir(repo)
	git := func(args ...string) {
		t.Helper()
		if out, err := exec.Command("git", args...).CombinedOutput(); err != nil {
			t.Fatalf("git %s: %v\n%s", strings.Join(args, " "), err, out)
		}
	}
	write := func(name, content string) {
		t.Helper()
		if err := os.WriteFile(name, []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	git("init", "-q", "-b", "main")
	if err := os.Mkdir("docs", 0o700); err != nil {
		t.Fatal(err)
	}
	write("docs/index.md", "contents\n")
	git("add", "docs")
	git("commit", "-qm", "add the index")
	git("switch", "-qc", "docs")
	write("docs/guide.md", "how to begin\n")
	git("add", "docs")
	git("commit", "-qm", "add the guide")
	git("switch", "-q", "main")
	return repo
}

// previewOf returns the command of args' --preview.
func previewOf(t *testing.T, args []string) string {
	t.Helper()
	for _, a := range args {
		if p, ok := strings.CutPrefix(a, "--preview="); ok {
			return p
		}
	}
	t.Fatalf("no --preview in %q", args)
	return ""
}

// placeholder is one of fzf's placeholders: {}, {N} or {N..}.
var placeholder = regexp.MustCompile(`\{(\d*)(\.\.)?\}`)

// fzfExpand puts row in place of preview's placeholders, as fzf does with
// --delimiter=\t: {} is the row, {N} its Nth field and {N..} its fields from
// the Nth on, each trimmed and single-quoted.
func fzfExpand(preview, row string) string {
	fields := strings.Split(row, "\t")
	return placeholder.ReplaceAllStringFunc(preview, func(p string) string {
		m := placeholder.FindStringSubmatch(p)
		s := row
		if n, err := strconv.Atoi(m[1]); err == nil {
			s = fields[n-1]
			if m[2] != "" {
				s = strings.Join(fields[n-1:], "\t")
			}
		}
		return shellQuote(strings.TrimSpace(s))
	})
}
