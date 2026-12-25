package main

// The log picker's file step for several commits, those marked with Tab in the
// step before (__git_log in .config/shell/functions/git.bash): log-tree prints
// their files in one list, each commit's tree (tree.go) under a row of its own,
// and log-tree-quote turns the rows fzf accepts into the words of the command
// the picker prints.
//
// A row is tree's with its commit as a field before the path, NUL-terminated
// for fzf --read0:
//
//	TREE 0x1f COMMIT 0x1f PATH
//
// COMMIT is the abbreviated hash the preview hands git show. A commit's own row
// shows ● with the hash and the subject, and has an empty PATH, which the
// preview reads as every file of the commit. The subject is whatever the
// commit's author wrote, so its control characters become spaces, as in
// log-rows' rows: a 0x1f would end TREE there and pass the text after it off as
// COMMIT, which git show could take for an option (--output=FILE).
//
// The commits come in git log's order, the newest first, whatever order they
// were marked in. log-tree-quote lists them again to map the rows' indices, as
// tree-quote does: what a commit holds can't change in between.

import (
	"errors"
	"fmt"
	"io"
	"slices"
	"strconv"
	"strings"
)

// commitDot marks a commit's own row, in the pointer colour of the pickers' fzf.
const commitDot = "\x1b[1;38;2;114;114;237m●" + colorReset

// commitTree is one of the commits listed: its abbreviated hash, its subject
// and the rows of its files.
type commitTree struct {
	hash    string
	subject string
	rows    []treeRow
}

// records are the commit's own row, then its files', as the picker's fzf reads
// them (see the top of the file).
func (t commitTree) records() string {
	var b strings.Builder
	b.WriteString(commitDot + " " + t.hash + " " + t.subject + "\x1f" + t.hash + "\x1f\x00")
	for _, row := range t.rows {
		b.WriteString(row.shown() + "\x1f" + t.hash + "\x1f" + row.path + "\x00")
	}
	return b.String()
}

// files is how many files the commit holds, which its directories' rows leave
// out.
func (t commitTree) files() int {
	n := 0
	for _, row := range t.rows {
		if !row.isDir() {
			n++
		}
	}
	return n
}

// commitTrees returns the trees of the commits revs names, in git log's order.
func commitTrees(git func(args ...string) (string, error), revs []string) ([]commitTree, error) {
	out, err := git(slices.Concat(
		[]string{"log", "--no-walk", "--no-color", "--no-show-signature", "--format=%h%x00%s", "--end-of-options"},
		revs, []string{"--"})...)
	if err != nil {
		return nil, err
	}
	trees := make([]commitTree, 0, len(revs))
	for _, line := range strings.Split(strings.TrimSuffix(out, "\n"), "\n") {
		hash, subject, ok := strings.Cut(line, "\x00")
		if !ok {
			return nil, fmt.Errorf("git log: unreadable line %q", line)
		}
		t := commitTree{hash: hash, subject: printable(subject)}
		if t.rows, err = treeList(git, "commit", hash); err != nil {
			return nil, err
		}
		trees = append(trees, t)
	}
	return trees, nil
}

// firstPicked returns the file Neovim's own gl starts on, and its commit: the
// first file picked, in the order picked, of the first commit with one. The
// rows picked are numbered from 0 across the commits, each commit's own row
// before its files'. A commit's row or a directory's is no pick, and ok is
// false without one.
func firstPicked(trees []commitTree, picked []int) (hash, path string, ok bool) {
	first := 1 // the first of the tree's rows, past its commit's own
	for _, t := range trees {
		for _, n := range picked {
			if i := n - first; i >= 0 && i < len(t.rows) && !t.rows[i].isDir() {
				return t.hash, t.rows[i].path, true
			}
		}
		first += len(t.rows) + 1
	}
	return "", "", false
}

// logTreeQuote returns the words that have Neovim's own gl (its gl.nvim) start
// on the rows whose indices are on r (fzf's --print0 output of --accept-nth
// '{n}'): on the file firstPicked finds (GL_PATH, from the repo root) in its
// commit (GL_COMMIT), with all of the commits listed (GL_COMMITS). It returns
// nothing when no file was picked, and lists nothing when nothing was.
func logTreeQuote(git func(args ...string) (string, error), r io.Reader, revs []string) (string, error) {
	data, err := io.ReadAll(r)
	if err != nil {
		return "", err
	}
	entries := splitList(string(data))
	if len(entries) == 0 {
		return "", nil
	}
	trees, err := commitTrees(git, revs)
	if err != nil {
		return "", err
	}
	have := 0
	hashes := make([]string, len(trees))
	for i, t := range trees {
		have += 1 + len(t.rows)
		hashes[i] = t.hash
	}
	picked, err := rowIndices(entries, have)
	if err != nil {
		return "", err
	}
	hash, path, ok := firstPicked(trees, picked)
	if !ok {
		return "", nil
	}
	return "GL_COMMIT=" + hash + " GL_COMMITS=" + shellQuote(strings.Join(hashes, " ")) + " GL_PATH=" + shellQuote(path), nil
}

// runLogTree dispatches log-tree, which writes the commits' rows, or with
// --count the number of their files, and log-tree-quote, which reads the picked
// rows' indices on r and writes the words for them.
func runLogTree(cmd string, args []string, git func(args ...string) (string, error), r io.Reader, w io.Writer) error {
	count := cmd == "log-tree" && len(args) > 0 && args[0] == "--count"
	if count {
		args = args[1:]
	}
	if len(args) == 0 {
		return errors.New("usage: git-hunk-pick log-tree [--count] REV..., or log-tree-quote REV...  (the picked rows' indices on stdin)")
	}

	if cmd == "log-tree-quote" {
		words, err := logTreeQuote(git, r, args)
		if err != nil || words == "" {
			return err
		}
		_, err = io.WriteString(w, words+"\n")
		return err
	}

	trees, err := commitTrees(git, args)
	if err != nil {
		return err
	}
	if count {
		n := 0
		for _, t := range trees {
			n += t.files()
		}
		_, err = io.WriteString(w, strconv.Itoa(n)+"\n")
		return err
	}
	var b strings.Builder
	for _, t := range trees {
		b.WriteString(t.records())
	}
	_, err = io.WriteString(w, b.String())
	return err
}
