package main

import (
	"cmp"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	fzf "github.com/junegunn/fzf/src"
	"golang.org/x/sync/errgroup"
)

// errFzfCancel signals that the user dismissed fzf (Esc / Ctrl-C). main()
// translates it to a clean exit so deferred cleanup in callers still runs.
var errFzfCancel = errors.New("fzf canceled")

func main() {
	if len(os.Args) < 2 {
		fmt.Fprintln(os.Stderr, "usage: git-branches <worktree|worktree-add|worktree-switch|switch|merge|cherry-pick|diff-branches|worktree-remove|stash-apply>")
		os.Exit(1)
	}

	// Every subcommand but worktree-switch needs a work tree. Exit silently
	// when invoked outside one so leader-key chords stay quiet in unrelated
	// directories. worktree-switch also lists the repositories below the
	// directory it runs in, so it runs anywhere, and stays quiet itself when
	// it finds nowhere to go.
	if os.Args[1] != "worktree-switch" {
		if err := exec.Command("git", "rev-parse", "--is-inside-work-tree").Run(); err != nil {
			return
		}
	}

	var err error
	switch os.Args[1] {
	case "worktree":
		err = worktreeList()
	case "switch":
		err = switchBranch()
	case "merge":
		err = mergeBranch()
	case "cherry-pick":
		err = cherryPick()
	case "diff-branches":
		err = diffBranches()
	case "worktree-add":
		err = worktreeAdd()
	case "worktree-remove":
		err = worktreeRemove()
	case "worktree-switch":
		err = worktreeSwitch()
	case "stash-apply":
		err = stashApply()
	default:
		fmt.Fprintf(os.Stderr, "unknown subcommand: %s\n", os.Args[1])
		os.Exit(1)
	}

	if err != nil {
		if errors.Is(err, errFzfCancel) {
			return
		}
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

// runGit invokes git and returns its stdout. On a non-zero exit, the returned
// error includes git's stderr instead of the opaque "exit status N" that
// *exec.ExitError formats to by default.
func runGit(args ...string) ([]byte, error) {
	out, err := exec.Command("git", args...).Output()
	if err != nil {
		if exitErr, ok := err.(*exec.ExitError); ok && len(exitErr.Stderr) > 0 {
			return out, fmt.Errorf("git %s: %s", strings.Join(args, " "), strings.TrimSpace(string(exitErr.Stderr)))
		}
		return out, err
	}
	return out, nil
}

func gitLines(args ...string) ([]string, error) {
	out, err := runGit(args...)
	if err != nil {
		return nil, err
	}
	s := strings.TrimRight(string(out), "\n")
	if s == "" {
		return nil, nil
	}
	return strings.Split(s, "\n"), nil
}

func gitLine(args ...string) (string, error) {
	out, err := runGit(args...)
	return strings.TrimRight(string(out), "\n"), err
}

func getPager() string {
	p, _ := gitLine("config", "core.pager")
	if p == "" {
		return "cat"
	}
	return p
}

func shellQuote(s string) string {
	return "'" + strings.ReplaceAll(s, "'", "'\\''") + "'"
}

type worktree struct {
	path     string
	head     string // full sha
	branch   string // refs/heads/foo, "" if detached or bare
	detached bool
	bare     bool
	locked   bool
}

// listWorktrees parses `git worktree list --porcelain` run in dir: the
// worktrees of the repository dir is in. The first entry is the main
// worktree. Robust against paths with spaces and detached/bare/locked
// worktrees, unlike the plain whitespace-delimited format.
func listWorktrees(dir string) ([]worktree, error) {
	out, err := runGit("-C", dir, "worktree", "list", "--porcelain")
	if err != nil {
		return nil, err
	}
	var worktrees []worktree
	var cur *worktree
	for _, line := range strings.Split(string(out), "\n") {
		if line == "" {
			if cur != nil {
				worktrees = append(worktrees, *cur)
				cur = nil
			}
			continue
		}
		if cur == nil {
			cur = &worktree{}
		}
		switch {
		case strings.HasPrefix(line, "worktree "):
			cur.path = line[len("worktree "):]
		case strings.HasPrefix(line, "HEAD "):
			cur.head = line[len("HEAD "):]
		case strings.HasPrefix(line, "branch "):
			cur.branch = line[len("branch "):]
		case line == "detached":
			cur.detached = true
		case line == "bare":
			cur.bare = true
		case line == "locked", strings.HasPrefix(line, "locked "):
			cur.locked = true
		}
	}
	if cur != nil {
		worktrees = append(worktrees, *cur)
	}
	return worktrees, nil
}

// worktreeChoice renders a worktree as a tab-delimited fzf line:
//
//	base \t shortSHA \t label \t path \t target
//
// Columns 1-3 are shown; column 4 is the worktree path (the cd/removal target);
// column 5 is the raw ref — branch name, or the full sha when detached — used
// as the ref in a --preview command. label is "[branch]" or "(detached)". ok is
// false for bare worktrees, which have no working tree to cd into or remove.
// Callers must not pre-quote column 5: fzf single-quotes every {N} during
// --preview interpolation, so embedded quotes would survive into the git arg.
func worktreeChoice(wt worktree) (line string, ok bool) {
	if wt.bare {
		return "", false
	}
	target := wt.head
	if !wt.detached && wt.branch != "" {
		target = strings.TrimPrefix(wt.branch, "refs/heads/")
	}
	return fmt.Sprintf("%s\t%s\t%s\t%s\t%s",
		filepath.Base(wt.path), shortHead(wt), worktreeLabel(wt), wt.path, target), true
}

// shortHead is wt's commit, cut to 7 characters.
func shortHead(wt worktree) string {
	if len(wt.head) > 7 {
		return wt.head[:7]
	}
	return wt.head
}

// worktreeLabel is "[branch]" for the branch checked out in wt, else
// "(detached)".
func worktreeLabel(wt worktree) string {
	if wt.detached || wt.branch == "" {
		return "(detached)"
	}
	return "[" + strings.TrimPrefix(wt.branch, "refs/heads/") + "]"
}

type branchInfo struct {
	current   string // attached: short branch name; detached: short commit sha
	detached  bool
	here      string // the local branch checked out in this worktree, "" if detached
	branches  []string
	worktrees map[string]string // branch → worktree path
	remote    map[string]bool   // branch → true iff it came from refs/remotes
	local     map[string]string // remote branch → its name without the remote
	pager     string
}

// detectHead returns the short branch name when HEAD points at a branch, or
// the abbreviated commit sha when HEAD is detached. The bool is true iff
// detached. Using `symbolic-ref -q --short` (quiet on failure) avoids the
// `git rev-parse --abbrev-ref HEAD` quirk that returns the literal string
// "HEAD" in detached mode — which then poisons every header and diff range
// that interpolates it.
func detectHead() (string, bool, error) {
	if name, err := gitLine("symbolic-ref", "-q", "--short", "HEAD"); err == nil && name != "" {
		return name, false, nil
	}
	sha, err := gitLine("rev-parse", "--short", "HEAD")
	if err != nil {
		return "", false, err
	}
	return sha, true, nil
}

// fetchBranches concurrently fetches the current branch, the local and
// remote-tracking branches (with their worktree paths), the list of configured
// remotes, and the pager. Locals and remotes are queried separately via
// for-each-ref so a local branch like `feature/foo` is never mistaken for a
// `feature/foo` remote-tracking ref. When dedupRemote is true, a remote-
// tracking branch is hidden iff a local branch with the same logical name
// exists; "logical name" is computed by stripping a known remote prefix
// (longest match wins, so a remote literally named `origin/mirror` is handled
// before falling back to `origin`). Branches that survive from refs/remotes are
// recorded in the returned `remote` set — `git switch` needs different flags
// for those than for locals. `here` is the local branch checked out in this
// worktree: the one for-each-ref's %(HEAD) stars, as git branch does.
func fetchBranches(excludeCurrent, dedupRemote bool) (*branchInfo, error) {
	var current, pager, here string
	var detached bool
	var refRaw, remotes []string

	var g errgroup.Group
	g.Go(func() error {
		var err error
		current, detached, err = detectHead()
		return err
	})
	g.Go(func() error {
		var err error
		// The worktree's path comes last, so that a tab in it stays in it.
		refRaw, err = gitLines("for-each-ref",
			"--format=%(HEAD)%09%(refname)%09%(symref)%09%(worktreepath)",
			"refs/heads", "refs/remotes")
		return err
	})
	g.Go(func() error {
		// A repo can legitimately have zero remotes; ignore errors.
		remotes, _ = gitLines("remote")
		return nil
	})
	g.Go(func() error {
		pager = getPager()
		return nil
	})
	if err := g.Wait(); err != nil {
		return nil, err
	}

	localSet := map[string]bool{}
	worktrees := map[string]string{}
	var locals []string

	type remoteBranch struct {
		display string // e.g. "origin/main" or "upstream/feature/foo"
		logical string // e.g. "main" or "feature/foo" — used for dedupe vs local
	}
	var remoteList []remoteBranch

	for _, line := range refRaw {
		parts := strings.SplitN(line, "\t", 4)
		if len(parts) < 4 {
			continue
		}
		head, ref, symref, worktreePath := parts[0], parts[1], parts[2], parts[3]
		if ref == "" || symref != "" {
			continue
		}
		switch {
		case strings.HasPrefix(ref, "refs/heads/"):
			name := strings.TrimPrefix(ref, "refs/heads/")
			localSet[name] = true
			locals = append(locals, name)
			if worktreePath != "" {
				worktrees[name] = worktreePath
			}
			if head == "*" {
				here = name
			}
		case strings.HasPrefix(ref, "refs/remotes/"):
			short := strings.TrimPrefix(ref, "refs/remotes/")
			bestRemote := ""
			for _, r := range remotes {
				if r != "" && strings.HasPrefix(short, r+"/") && len(r) > len(bestRemote) {
					bestRemote = r
				}
			}
			logical := short
			if bestRemote != "" {
				logical = short[len(bestRemote)+1:]
			}
			remoteList = append(remoteList, remoteBranch{display: short, logical: logical})
		}
	}

	var all []string
	remoteSet := map[string]bool{}
	localNames := map[string]string{}
	for _, name := range locals {
		if excludeCurrent && name == current {
			continue
		}
		all = append(all, name)
	}
	for _, rb := range remoteList {
		if dedupRemote && localSet[rb.logical] {
			continue
		}
		all = append(all, rb.display)
		remoteSet[rb.display] = true
		if rb.logical != rb.display {
			localNames[rb.display] = rb.logical
		}
	}

	return &branchInfo{
		current:   current,
		detached:  detached,
		here:      here,
		branches:  all,
		worktrees: worktrees,
		remote:    remoteSet,
		local:     localNames,
		pager:     pager,
	}, nil
}

// previewWindow is every picker's preview window: below the list, in three
// quarters of fzf's height, as gl's (git.bash), so that the list has the full
// width. Its first line, the focused row the preview echoes, stays at the top
// as the rest scrolls (~1).
const previewWindow = "--preview-window=down,75%,border-top,wrap,~1"

// runFzf runs fzf on lines, in-process through its library, and returns the
// selection, one item per line. args apply after $FZF_DEFAULT_OPTS_FILE and
// $FZF_DEFAULT_OPTS, as they do on the fzf command line. Returns "" on no
// match, and errFzfCancel when the user dismisses fzf (Esc/Ctrl-C) so callers
// can unwind cleanly.
func runFzf(lines []string, args ...string) (string, error) {
	opts, err := fzf.ParseOptions(true, args)
	if err != nil {
		return "", fmt.Errorf("fzf: %w", err)
	}

	// The whole list is queued before fzf starts, so no goroutine is left
	// blocked on a send when fzf exits before reading every line.
	in := make(chan string, len(lines))
	for _, line := range lines {
		in <- line
	}
	close(in)
	opts.Input = in

	// fzf sends each selected item on Output before Run returns, so closing
	// it after Run ends the collector with the whole selection.
	out := make(chan string)
	opts.Output = out
	done := make(chan []string)
	go func() {
		var selected []string
		for item := range out {
			selected = append(selected, item)
		}
		done <- selected
	}()

	code, err := fzf.Run(opts)
	close(out)
	selected := <-done

	switch code {
	case fzf.ExitOk:
		return strings.Join(selected, "\n"), nil
	case fzf.ExitNoMatch:
		return "", nil
	case fzf.ExitInterrupt:
		return "", errFzfCancel
	}
	if err == nil {
		err = fmt.Errorf("exit status %d", code)
	}
	return "", fmt.Errorf("fzf: %w", err)
}

// worktreeList emits branches not already checked out as a worktree,
// skipping remote branches when a local counterpart exists.
func worktreeList() error {
	info, err := fetchBranches(false, true)
	if err != nil {
		return err
	}

	for _, b := range info.branches {
		if _, ok := info.worktrees[b]; !ok {
			fmt.Println(b)
		}
	}
	return nil
}

// switchBranch runs an interactive fzf picker and outputs the git command to run.
func switchBranch() error {
	info, err := fetchBranches(false, true)
	if err != nil {
		return err
	}

	args := append(switchArgs(info.current, info.pager), os.Args[2:]...)
	selected, err := runFzf(switchRows(info), args...)
	if err != nil {
		return err
	}
	if selected == "" {
		return nil
	}

	fmt.Print(switchCmd(selected))
	return nil
}

// switchRows renders info's branches as gbs's rows, each tab-delimited:
//
//	shown \t branch \t remote \t path
//
// Only shown is displayed (switchArgs): "* " on the branch checked out in this
// worktree, as git branch marks it, then, if a branch is checked out in another
// worktree, the directory name of each branch's worktree, padded so that the
// branches line up after it. With none elsewhere, that column would only name
// this worktree, on the row the "*" marks, so it is left out. The hidden fields
// are parsed back out of the pick (switchCmd): branch, as git switch takes it;
// remote, "r" on a remote-tracking branch; and path, empty for a branch checked
// out in no worktree, last so that a tab in it can't shift the others (a tab in
// the directory name shown becomes a space).
func switchRows(info *branchInfo) []string {
	names := make(map[string]string, len(info.worktrees))
	width, elsewhere := 0, false
	for _, b := range info.branches {
		if wt, ok := info.worktrees[b]; ok {
			names[b] = strings.ReplaceAll(filepath.Base(wt), "\t", " ")
			width = max(width, utf8.RuneCountInString(names[b]))
			elsewhere = elsewhere || b != info.here
		}
	}

	rows := make([]string, 0, len(info.branches))
	for _, b := range info.branches {
		mark := "  "
		if b == info.here {
			mark = "* "
		}
		shown := mark + b
		if elsewhere {
			shown = fmt.Sprintf("%s%-*s  %s", mark, width, names[b], b)
		}
		remote := ""
		if info.remote[b] {
			remote = "r"
		}
		rows = append(rows, strings.Join([]string{shown, b, remote, info.worktrees[b]}, "\t"))
	}
	return rows
}

// switchArgs are the fzf options gbs puts before the caller's: fzf splits
// switchRows' rows at tabs and shows, and so searches, the first field alone.
// The preview echoes it and the path of the branch's worktree, then the diff
// from current to the branch.
func switchArgs(current, pager string) []string {
	return []string{
		"--delimiter=\t",
		"--with-nth={1}",
		fmt.Sprintf("--preview=echo {1} {4..}; git diff --color=always --end-of-options %s..{2} -- | %s", shellQuote(current), pager),
		previewWindow,
	}
}

// switchCmd is the command gbs prints for row, the one picked of switchRows':
// a cd into the worktree the branch is checked out in, or else a git switch,
// here, to the branch.
func switchCmd(row string) string {
	parts := strings.SplitN(row, "\t", 4)
	if len(parts) < 4 || parts[1] == "" {
		return ""
	}
	branch, remote, path := parts[1], parts[2] == "r", parts[3]
	switch {
	case path != "":
		return "builtin cd " + shellQuote(path) + " "
	case remote:
		// `git switch origin/foo` is refused ("a branch is expected, got
		// remote branch"), and the --guess DWIM only fires for the bare short
		// name. --track creates the local branch, deriving its name from the
		// remote-tracking ref, and sets upstream — unambiguous even when the
		// same name exists on several remotes.
		return "git switch --track --end-of-options " + shellQuote(branch) + " "
	}
	return "git switch --end-of-options " + shellQuote(branch) + " "
}

// mergeBranch picks a branch and outputs a git merge command.
func mergeBranch() error {
	info, err := fetchBranches(true, true)
	if err != nil {
		return err
	}
	if info.detached {
		return fmt.Errorf("merge: HEAD is detached (at %s); check out a branch first", info.current)
	}

	args := []string{
		fmt.Sprintf("--header=merge into %s", info.current),
		"--bind=tab:down,btab:up",
		fmt.Sprintf("--preview=echo {}; git diff --color=always --end-of-options %s...{} -- | %s", shellQuote(info.current), info.pager),
		previewWindow,
	}
	args = append(args, os.Args[2:]...)

	selected, err := runFzf(info.branches, args...)
	if err != nil {
		return err
	}
	if selected == "" {
		return nil
	}

	fmt.Printf("git merge --end-of-options %s ", shellQuote(selected))
	return nil
}

// cherryPick picks a branch then commits from it, and outputs a git cherry-pick command.
func cherryPick() error {
	info, err := fetchBranches(true, true)
	if err != nil {
		return err
	}
	if info.detached {
		return fmt.Errorf("cherry-pick: HEAD is detached (at %s); check out a branch first", info.current)
	}

	// Step 1: pick a branch.
	branchArgs := []string{
		fmt.Sprintf("--header=cherry-pick into %s", info.current),
		"--preview=" + logPreview,
		previewWindow,
	}
	branchArgs = append(branchArgs, os.Args[2:]...)

	branch, err := runFzf(info.branches, branchArgs...)
	if err != nil {
		return err
	}
	if branch == "" {
		return nil
	}

	// Step 2: pick commits from that branch that are not in HEAD.
	commits, err := branchCommits(branch)
	if err != nil {
		return err
	}
	if len(commits) == 0 {
		return nil
	}

	commitArgs := []string{
		"--multi",
		"--bind=ctrl-a:select-all",
		fmt.Sprintf("--header=%s", branch),
		fmt.Sprintf("--preview=echo {}; git show --color=always --decorate {1} -- | %s", info.pager),
		previewWindow,
	}
	commitArgs = append(commitArgs, os.Args[2:]...)

	selected, err := runFzf(commits, commitArgs...)
	if err != nil {
		return err
	}
	if selected == "" {
		return nil
	}

	fmt.Print(cherryPickCmd(commits, selected))
	return nil
}

// cherryPickCmd is the command for the commits selected from commits (git log
// --oneline, newest first): oldest first, the order they were made in, since
// each may build on the one before. fzf returns a selection in list order, or
// in the order it was made, so its order is not used.
func cherryPickCmd(commits []string, selected string) string {
	picked := map[string]bool{}
	for _, line := range strings.Split(selected, "\n") {
		if fields := strings.Fields(line); len(fields) > 0 {
			picked[fields[0]] = true
		}
	}
	var quoted []string
	for i := len(commits) - 1; i >= 0; i-- {
		if fields := strings.Fields(commits[i]); len(fields) > 0 && picked[fields[0]] {
			quoted = append(quoted, shellQuote(fields[0]))
		}
	}
	if len(quoted) == 0 {
		return ""
	}
	return "git cherry-pick " + strings.Join(quoted, " ")
}

// logPreview is gcp's and gdb's preview of a branch: its log.
const logPreview = "echo {}; git log --oneline --color=always --end-of-options {} --"

// branchCommits lists the commits on branch that HEAD lacks, newest first, one
// git log --oneline line each, without color: cherryPickCmd finds the picked
// ones by their first field. As in every git command here, -- ends the
// revisions: without it, git refuses a branch that is also a path in the cwd
// (docs, beside a directory docs) as ambiguous.
func branchCommits(branch string) ([]string, error) {
	return gitLines("log", "--oneline", "--no-color", "--end-of-options", "HEAD.."+branch, "--")
}

// diffBranches picks 1-2 branches, then files from their diff, and outputs an editor command.
func diffBranches() error {
	info, err := fetchBranches(false, false)
	if err != nil {
		return err
	}

	// Step 1: pick 1 or 2 branches.
	branchArgs := []string{
		"--multi",
		"--preview=" + logPreview,
		previewWindow,
	}
	branchArgs = append(branchArgs, os.Args[2:]...)

	selected, err := runFzf(info.branches, branchArgs...)
	if err != nil {
		return err
	}
	if selected == "" {
		return nil
	}

	selectedBranches := strings.Split(selected, "\n")
	var branch1, branch2 string

	switch len(selectedBranches) {
	case 1:
		branch1 = selectedBranches[0]
		branch2 = info.current
	case 2:
		branch1 = selectedBranches[0]
		branch2 = selectedBranches[1]
	default:
		fmt.Fprintln(os.Stderr, "select 1 or 2 branches")
		return nil
	}

	// Step 2: pick files from the diff.
	files, err := diffFiles(branch1, branch2)
	if err != nil {
		return err
	}
	if len(files) == 0 {
		return nil
	}

	repoRoot, _ := gitLine("rev-parse", "--show-toplevel")
	cdup, _ := gitLine("rev-parse", "--show-cdup")

	fileArgs := []string{
		"--multi",
		"--bind=ctrl-a:select-all",
		fmt.Sprintf("--preview=echo {}; cd %s && git diff --color=always --end-of-options %s %s -- {} | %s",
			shellQuote(repoRoot), shellQuote(branch1), shellQuote(branch2), info.pager),
		previewWindow,
	}
	fileArgs = append(fileArgs, os.Args[2:]...)

	selectedFiles, err := runFzf(files, fileArgs...)
	if err != nil {
		return err
	}
	if selectedFiles == "" {
		return nil
	}

	editor := os.Getenv("EDITOR")
	if editor == "" {
		editor = "vi"
	}

	fmt.Print(editorCmd(editor, cdup, strings.Split(selectedFiles, "\n")))
	return nil
}

// diffFiles lists the files that differ between rev1 and rev2, relative to the
// repo root.
func diffFiles(rev1, rev2 string) ([]string, error) {
	return gitLines("diff", "--name-only", "--end-of-options", rev1, rev2, "--")
}

// editorCmd is the command diff-branches prints to open the picked files: each
// root-relative path prefixed with cdup so it resolves from the user's CWD, and
// all of them after --, since nvim runs a +cmd argument as an Ex command (a
// file named "+so x.vim", at the root where cdup is empty, would source x.vim).
func editorCmd(editor, cdup string, files []string) string {
	var quoted []string
	for _, f := range files {
		if f != "" {
			quoted = append(quoted, shellQuote(cdup+f))
		}
	}
	return editor + " -- " + strings.Join(quoted, " ")
}

func worktreeAdd() error {
	var info *branchInfo
	var currentCommit string
	var worktrees []worktree

	var g errgroup.Group
	g.Go(func() error {
		var err error
		info, err = fetchBranches(false, true)
		return err
	})
	g.Go(func() error {
		var err error
		currentCommit, err = gitLine("rev-parse", "--short", "HEAD")
		return err
	})
	g.Go(func() error {
		var err error
		worktrees, err = listWorktrees(".")
		return err
	})
	if err := g.Wait(); err != nil {
		return err
	}
	if len(worktrees) == 0 {
		return nil
	}

	var available []string
	for _, b := range info.branches {
		if _, ok := info.worktrees[b]; !ok {
			available = append(available, b)
		}
	}
	if len(available) == 0 {
		return nil
	}

	currentDir, err := os.Getwd()
	if err != nil {
		return err
	}
	branchLabel := "[" + info.current + "]"
	if info.detached {
		branchLabel = "(detached)"
	}
	header := fmt.Sprintf("%s\t%s\t%s", filepath.Base(currentDir), currentCommit, branchLabel)

	fzfArgs := []string{
		fmt.Sprintf("--header=%s", header),
		fmt.Sprintf("--preview=echo {}; git diff --color=always --end-of-options %s..{} -- | %s",
			shellQuote(info.current), info.pager),
		previewWindow,
	}
	fzfArgs = append(fzfArgs, os.Args[2:]...)

	selected, err := runFzf(available, fzfArgs...)
	if err != nil {
		return err
	}
	if selected == "" {
		return nil
	}

	// Pick a fresh sibling-of-main-worktree directory name. Anchoring to the
	// main worktree (rather than CWD) means `gwa` invoked from inside an
	// existing sibling worktree still proposes the right slot — using `..` from
	// CWD would otherwise resolve to a different parent and could collide with
	// the main checkout or an unrelated directory.
	baseDir := filepath.Dir(worktrees[0].path)
	repoName := filepath.Base(worktrees[0].path)
	const maxAttempts = 1000
	var worktreePath string
	for n := 1; n <= maxAttempts; n++ {
		candidate := filepath.Join(baseDir, fmt.Sprintf("%s_%d", repoName, n))
		// Lstat (not Stat) so a dangling symlink at the candidate path is
		// treated as "exists" rather than ErrNotExist — otherwise we'd hand
		// `git worktree add` a path it would either reject or write through.
		_, err := os.Lstat(candidate)
		if errors.Is(err, fs.ErrNotExist) {
			worktreePath = candidate
			break
		}
		// Any other state (exists as dir/file/symlink, EACCES, EIO, ...) means
		// we can't safely use this name. Skip rather than breaking the loop,
		// which would have reused a directory that happened to be unreadable.
	}
	if worktreePath == "" {
		return fmt.Errorf("worktree-add: no free directory name under %s within %d tries", baseDir, maxAttempts)
	}

	fmt.Print(worktreeAddCmd(worktreePath, selected, info.local[selected]))
	return nil
}

// worktreeAddCmd is the command gwa prints for branch at path. local is a
// remote-only branch's name without its remote, and empty for a local branch:
// given origin/feat as is, git worktree add checks the remote-tracking ref out
// detached, so it gets a local branch tracking it instead, as gbs's git switch
// --track does.
func worktreeAddCmd(path, branch, local string) string {
	add := "git worktree add --end-of-options " + shellQuote(path) + " " + shellQuote(branch)
	if local != "" {
		add = "git worktree add --track -b " + shellQuote(local) + " --end-of-options " + shellQuote(path) + " " + shellQuote(branch)
	}
	return add + " && builtin cd " + shellQuote(path) + " "
}

// worktreeRemove picks worktrees to remove and outputs the shell commands to execute.
func worktreeRemove() error {
	var currentBranch, currentCommit, pager string
	var detached bool
	var worktrees []worktree

	var g errgroup.Group
	g.Go(func() error {
		var err error
		currentBranch, detached, err = detectHead()
		return err
	})
	g.Go(func() error {
		var err error
		currentCommit, err = gitLine("rev-parse", "--short", "HEAD")
		return err
	})
	g.Go(func() error {
		var err error
		worktrees, err = listWorktrees(".")
		return err
	})
	g.Go(func() error {
		pager = getPager()
		return nil
	})
	if err := g.Wait(); err != nil {
		return err
	}
	if len(worktrees) < 2 {
		return nil
	}

	mainWorktree := worktrees[0].path
	currentDir, err := os.Getwd()
	if err != nil {
		return err
	}

	dirName := filepath.Base(currentDir)
	branchLabel := "[" + currentBranch + "]"
	if detached {
		branchLabel = "(detached)"
	}
	header := fmt.Sprintf("%s\t%s\t%s", dirName, currentCommit, branchLabel)

	// worktrees[0] is the main worktree — never removable — so skip it. The
	// tab-delimited column layout is documented on worktreeChoice; here column
	// 5 is the diff target fed to the --preview below.
	var displayLines []string
	for _, wt := range worktrees[1:] {
		if line, ok := worktreeChoice(wt); ok {
			displayLines = append(displayLines, line)
		}
	}
	if len(displayLines) == 0 {
		return nil
	}

	fzfArgs := []string{
		"--multi",
		"--bind=ctrl-a:select-all",
		fmt.Sprintf("--header=%s", header),
		"--with-nth=1,2,3",
		"--delimiter=\t",
		fmt.Sprintf("--preview=echo {1} {2} {3}; git diff --color=always --end-of-options %s..{5} -- | %s",
			shellQuote(currentBranch), pager),
		previewWindow,
	}
	fzfArgs = append(fzfArgs, os.Args[2:]...)

	selected, err := runFzf(displayLines, fzfArgs...)
	if err != nil {
		return err
	}
	if selected == "" {
		return nil
	}

	var selectedPaths []string
	for _, line := range strings.Split(selected, "\n") {
		parts := strings.SplitN(line, "\t", 5)
		if len(parts) < 4 {
			continue
		}
		selectedPaths = append(selectedPaths, parts[3])
	}
	if len(selectedPaths) == 0 {
		return nil
	}

	fmt.Print(worktreeRemoveCmd(currentDir, mainWorktree, selectedPaths))
	return nil
}

// worktreeRemoveCmd is the command gwr prints to remove paths. It cds to the
// main worktree first when the shell's directory, cwd, is one of them or lies
// below one: removing it would leave the shell in a deleted directory.
func worktreeRemoveCmd(cwd, mainWorktree string, paths []string) string {
	var cmds []string
	for _, p := range paths {
		if within(cwd, p) {
			cmds = append(cmds, "builtin cd "+shellQuote(mainWorktree))
			break
		}
	}
	for _, p := range paths {
		cmds = append(cmds, "git worktree remove --end-of-options "+shellQuote(p))
	}
	return strings.Join(append(cmds, "ls"), " && ")
}

// within reports whether dir is root or lies below it.
func within(dir, root string) bool {
	rel, err := filepath.Rel(root, dir)
	return err == nil && rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator))
}

// searchTimeout bounds gws's search for the repositories below the directory
// it runs in: a search of home takes under a second, one of / would go on for
// minutes.
const searchTimeout = 2 * time.Second

// worktreeSwitch lists worktrees and outputs a `cd` into the selected one:
// those of the repository the cwd is in, and of every repository below the
// cwd, nested clones and submodules included (switchWorktrees), so it runs
// outside a repository too. Unlike switchBranch (branch-centric, includes
// branches with no worktree), this lists only checked-out worktrees, so it is
// a fast jump between parallel checkouts. The picker stays quiet unless there
// is a worktree to go to besides the one the cwd is in.
func worktreeSwitch() error {
	cwd, err := os.Getwd()
	if err != nil {
		return err
	}
	// git records each worktree's path resolved, so the search starts from the
	// resolved cwd: the paths it finds are then git's, and a cwd reached
	// through a symlink is searched too (the search follows no symlink).
	root, err := filepath.EvalSymlinks(cwd)
	if err != nil {
		return err
	}
	wts, here, cut := switchWorktrees(root, time.Now().Add(searchTimeout))
	if len(wts) == 0 || (len(wts) == 1 && here == 0) {
		return nil
	}

	// Home, resolved like the paths, for tilde; "" shows the paths whole.
	home, err := os.UserHomeDir()
	if err == nil {
		home, err = filepath.EvalSymlinks(home)
	}
	if err != nil {
		home = ""
	}

	header := tilde(root, home)
	if here >= 0 {
		header += "  " + shortHead(wts[here]) + "  " + worktreeLabel(wts[here])
	}
	if cut {
		header += fmt.Sprintf("  (stopped searching after %v)", searchTimeout)
	}

	args := append(worktreeSwitchArgs(header), os.Args[2:]...)
	selected, err := runFzf(worktreeSwitchRows(wts, root, home), args...)
	if err != nil {
		return err
	}
	fmt.Print(worktreeSwitchCmd(selected))
	return nil
}

// switchWorktrees lists the worktrees gws offers when run in root: those of
// the repository root is in, the main one first as git lists them, then
// those of each repository findRepos finds below root, in its order. Each
// comes once, and none bare: there is nothing to cd into. here is the index
// of the worktree root is in, -1 outside one; cut, that the search stopped at
// deadline. Where git fails, that repository alone is left out: outside a
// repository, root has no worktrees of its own, and a nested one git can't
// read (a .git file whose git dir is gone, one another user owns) leaves the
// others listed.
func switchWorktrees(root string, deadline time.Time) (wts []worktree, here int, cut bool) {
	var own []worktree
	var repos []string
	var g errgroup.Group
	g.Go(func() error {
		own, _ = listWorktrees(root)
		return nil
	})
	g.Go(func() error {
		repos, cut = findRepos(root, deadline)
		return nil
	})
	_ = g.Wait() // neither returns an error

	seen := make(map[string]bool)
	add := func(list []worktree) {
		for _, wt := range list {
			if !wt.bare && !seen[wt.path] {
				seen[wt.path] = true
				wts = append(wts, wt)
			}
		}
	}
	add(own)

	// The worktree root is in is the deepest of those holding it: a worktree
	// can lie in another of its repository's (.claude/worktrees/x).
	here = -1
	for i, wt := range wts {
		if within(root, wt.path) && (here < 0 || len(wt.path) > len(wts[here].path)) {
			here = i
		}
	}

	// A directory found that is one of these worktrees needs no git of its
	// own; git runs in the others in parallel, their lists kept in order.
	repos = slices.DeleteFunc(repos, func(dir string) bool { return seen[dir] })
	lists := make([][]worktree, len(repos))
	var lg errgroup.Group
	lg.SetLimit(runtime.NumCPU())
	for i, dir := range repos {
		lg.Go(func() error {
			lists[i], _ = listWorktrees(dir)
			return nil
		})
	}
	_ = lg.Wait() // no goroutine returns an error
	for _, list := range lists {
		add(list)
	}
	return wts, here, cut
}

// findRepos lists the directories below root that hold a .git, a directory
// or a file (a linked worktree's, a submodule's, a repository's whose git dir
// is elsewhere), in tree order: the ones inside a directory right after it.
// It reads the directories of each level in parallel, a level at a time: one
// directory at a time, a search of home takes seconds. It follows no
// symlink, and doesn't descend into a .git or a node_modules. It stops at
// deadline, cut then true, with what it found until then.
func findRepos(root string, deadline time.Time) (repos []string, cut bool) {
	level := []string{root}
	for len(level) > 0 && !cut {
		subs := make([][]string, len(level))
		found := make([]bool, len(level))
		var g errgroup.Group
		g.SetLimit(runtime.NumCPU())
		for i, dir := range level {
			if time.Now().After(deadline) {
				cut = true
				break
			}
			g.Go(func() error {
				subs[i], found[i] = scanDir(dir)
				return nil
			})
		}
		_ = g.Wait() // no goroutine returns an error
		var next []string
		for i, dir := range level {
			if found[i] && dir != root {
				repos = append(repos, dir)
			}
			next = append(next, subs[i]...)
		}
		level = next
	}
	sep := string(filepath.Separator)
	slices.SortFunc(repos, func(a, b string) int {
		return slices.Compare(strings.Split(a, sep), strings.Split(b, sep))
	})
	return repos, cut
}

// scanDir reads dir for findRepos: the directories in it to search next, and
// whether it holds a .git. Of a directory it can't read, it keeps what
// ReadDir read before failing, if anything.
func scanDir(dir string) (subs []string, repo bool) {
	entries, _ := os.ReadDir(dir)
	for _, e := range entries {
		switch {
		case e.Name() == ".git":
			repo = true
		case e.IsDir() && e.Name() != "node_modules":
			subs = append(subs, filepath.Join(dir, e.Name()))
		}
	}
	return subs, repo
}

// worktreeSwitchRows renders wts as gws's rows, each tab-delimited:
//
//	shown \t path
//
// Only shown is displayed: the worktree's location, padded so that the
// commits line up after it, then its short commit and its branch. path,
// hidden, is the cd target, last so that a tab in it can't shift the fields
// (a tab in the location shown becomes a space).
func worktreeSwitchRows(wts []worktree, root, home string) []string {
	locs := make([]string, len(wts))
	width := 0
	for i, wt := range wts {
		locs[i] = strings.ReplaceAll(location(wt.path, root, home), "\t", " ")
		width = max(width, utf8.RuneCountInString(locs[i]))
	}
	rows := make([]string, len(wts))
	for i, wt := range wts {
		rows[i] = fmt.Sprintf("%-*s  %s  %s\t%s", width, locs[i], shortHead(wt), worktreeLabel(wt), wt.path)
	}
	return rows
}

// location is how gws shows path: relative to root, the directory it runs
// in, when path is root (".") or lies below it, else as tilde writes it.
func location(path, root, home string) string {
	if within(path, root) {
		if rel, err := filepath.Rel(root, path); err == nil {
			return rel
		}
	}
	return tilde(path, home)
}

// tilde is path with ~ for home when it is home or lies below it, else path.
func tilde(path, home string) string {
	if home == "" || !within(path, home) {
		return path
	}
	rel, err := filepath.Rel(home, path)
	if err != nil {
		return path
	}
	return filepath.Join("~", rel)
}

// worktreeSwitchArgs are the fzf options gws puts before the caller's: fzf
// splits worktreeSwitchRows' rows at tabs and shows, and so searches, the
// first field alone.
func worktreeSwitchArgs(header string) []string {
	return []string{
		"--header=" + header,
		"--delimiter=\t",
		"--with-nth={1}",
		"--preview=" + worktreeSwitchPreview,
		previewWindow,
	}
}

// worktreeSwitchCmd is the command gws prints for row, the one picked of
// worktreeSwitchRows': a cd into its worktree.
func worktreeSwitchCmd(row string) string {
	_, path, ok := strings.Cut(row, "\t")
	if !ok || path == "" {
		return ""
	}
	return "builtin cd " + shellQuote(path) + " "
}

// worktreeSwitchPreview is gws's preview of a worktreeSwitchRows row: the
// worktree's status, then its log, both read in the worktree, since its
// repository may not be the cwd's.
const worktreeSwitchPreview = "echo {1}; echo; git -C {2..} status --short --branch; echo; git -C {2..} log --oneline --color=always -n 20 --end-of-options HEAD --"

// stashApply picks a stash then files from it, and outputs the command that
// applies the stash's changes to them (stashApplyCmd).
func stashApply() error {
	var stashes []string
	var pager string

	var g errgroup.Group
	g.Go(func() error {
		var err error
		stashes, err = gitLines("stash", "list")
		return err
	})
	g.Go(func() error {
		pager = getPager()
		return nil
	})
	if err := g.Wait(); err != nil {
		return err
	}
	if len(stashes) == 0 {
		return nil
	}

	// Step 1: pick a stash.
	stashArgs := []string{
		"--header=select stash to apply",
		"--delimiter=:",
		fmt.Sprintf("--preview=echo {}; git stash show --color=always {1} | %s", pager),
		previewWindow,
	}
	stashArgs = append(stashArgs, os.Args[2:]...)

	selectedStash, err := runFzf(stashes, stashArgs...)
	if err != nil {
		return err
	}
	if selectedStash == "" {
		return nil
	}

	stashName := strings.SplitN(selectedStash, ":", 2)[0]

	stashRef, err := gitLine("rev-parse", stashName)
	if err != nil {
		return err
	}

	// Step 2: pick files from that stash. Paths are repo-root-relative;
	// `cd` the preview into the root, and prefix the emitted command's
	// pathspecs with cdup so they resolve from the user's CWD.
	files, err := gitLines("stash", "show", "--name-only", stashRef)
	if err != nil {
		return err
	}
	if len(files) == 0 {
		return nil
	}

	repoRoot, _ := gitLine("rev-parse", "--show-toplevel")
	cdup, _ := gitLine("rev-parse", "--show-cdup")

	fileArgs := []string{
		"--multi",
		"--bind=ctrl-a:select-all",
		"--header=select files to apply (ctrl-a: all)",
		fmt.Sprintf("--preview=echo {}; cd %s && git diff --color=always %s^ %s -- {} | %s",
			shellQuote(repoRoot), stashRef, stashRef, pager),
		previewWindow,
	}
	fileArgs = append(fileArgs, os.Args[2:]...)

	selectedFiles, err := runFzf(files, fileArgs...)
	if err != nil {
		return err
	}
	if selectedFiles == "" {
		return nil
	}

	// Use the resolved sha (not stash@{N}) so the command stays correct even if
	// another stash is pushed/popped between selection and execution — stash
	// reflog indices shift, but the sha doesn't move.
	fmt.Print(stashApplyCmd(stashRef, cdup, strings.Split(selectedFiles, "\n")))
	return nil
}

// stashApplyCmd is the command that applies what the stash at sha changed in
// files (repo-root-relative; cdup leads from the cwd to the root) to those
// files as they are now. git restore --source=<stash> replaced each file with
// the stash's copy, dropping every edit made since. apply --3way stages what
// it applies, refuses (applying nothing) when a file's worktree differs from
// its index, and leaves conflict markers where the stashed change overlaps a
// commit since. apply tells a worktree file from its index by the stat data
// cached there, to the second, so update-index --refresh goes first: a file
// saved or touched since the index last saw it, its contents unchanged, would
// be refused too. Every git run starts at the root: apply skips paths outside
// its cwd.
func stashApplyCmd(sha, cdup string, files []string) string {
	git := "git -C " + shellQuote(cmp.Or(cdup, "."))
	var quoted []string
	for _, f := range files {
		if f != "" {
			quoted = append(quoted, shellQuote(f))
		}
	}
	return fmt.Sprintf("%s update-index -q --refresh && %s --literal-pathspecs diff --binary %s %s -- %s | %s apply --3way && git status",
		git, git, shellQuote(sha+"^1"), shellQuote(sha), strings.Join(quoted, " "), git)
}
