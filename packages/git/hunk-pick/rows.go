package main

// The log and diff pickers (__git_log and __git_diff in
// .config/shell/functions/git.bash) lay out their rows alike: a commit's or a
// changed path's number from 1, right-aligned to the widest, its change, what
// it is, then its author and date flush right, with no colour of their own,
// so that fzf shows and highlights them as the rest of the row. log-rows
// prints the log picker's rows, a line each, and path-rows the diff pickers',
// NUL-terminated for fzf --read0. Their fields are 0x1f-separated, in the
// order the pickers' fzf options read them (see there).
//
// A change is + for a commit that only adds files or for a new path, - for a
// commit that only deletes some or for a deleted path, ~ otherwise, as delta
// labels a file's, in bold green, red or blue. A date is how long ago, as git
// words it (23 minutes ago), when that is less than an hour, and the local
// date and time otherwise, the year in two digits (26-10-24 14:30).
//
// A commit's row (log-rows [--all] COLUMNS):
//
//	NUMBER␠ 0x1f CHANGE 0x1f HASH 0x1f ␠SUBJECT␠ 0x1f AUTHOR, DATE
//
// is its fields in the order fzf shows them, which draws a 0x1f as nothing:
// so the picker needs no --with-nth, which keeps a second copy of every row,
// and fzf splits a row on one byte, not a regular expression (the 1.13M rows
// of nixpkgs load in about a second instead of 19). The subject is padded,
// or cut short with "..", so that the author and date end at column COLUMNS -
// 3, as wide as fzf's list (COLUMNS less its pointer, marker and scrollbar
// columns), every width counted in the columns a terminal draws (textWidth).
// A subject that starts with the verb its change stands for, as auto-commit
// writes them (Add, Delete or Remove, Update), loses it. A commit whose
// change isn't known yet (see below) shows none.
//
// log-rows lists the newest logPage commits, and log-rows --all the whole
// history, numbered alike, which the picker swaps in once its search is used
// or its cursor nears the page's end. Both take each commit's facts
// (commitFacts) from the log cache (logcache.go), which keeps them under the
// commit's hash: git keeps nothing that says what a commit did to files, so a
// change takes a tree diff (git log --name-status), 0.17 ms a commit in
// nixpkgs, 3 minutes for its whole history. log-rows reads the page's facts
// from git log (5 ms) and only their changes from the cache, diffing the
// commits it lacks and keeping what it learns, then starts log-fill
// (logfill.go) in the background, which fills the cache with the rest of the
// history, once. --all reads the history's order from git rev-list (0.8 s
// for nixpkgs) and the facts from the cache, asking git log only for those
// it lacks. The numbers are as wide as the history's count of commits: --all
// knows it, and keeps it in the cache for log-rows, which can't count without
// walking the whole history (0.6 s).
//
// A path's row (path-rows KIND COLUMNS, run from the repo root, as paths is):
//
//	PATH 0x1f CHANGE 0x1f PADDING AUTHOR, DATE 0x1f NUMBER
//
// PATH is the entry of the kind's list (see paths) as is, so that fzf hands
// it on whatever it holds; CHANGE is gdc's (staged) staged change, gdd's
// (unstaged) unstaged one and gda's (changed) the file's against HEAD, as git
// status lists them. git status leaves out the untracked files (-uno: the
// list's own search found them, and a second one would walk the whole work
// tree again), so a path it doesn't list is new, and so is one in gdd's list
// that it lists with no unstaged change (git rm --cached). AUTHOR is the name
// git will commit the change under (user.name): git keeps none for a change
// not committed. DATE is when the file was last saved; a deleted file has
// none. PADDING ends the author and date at column COLUMNS - 3, the width of
// fzf's list, as a commit's row ends.

import (
	"bufio"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

// The changes' badges, each two columns wide.
const (
	addBadge    = "\x1b[1;38;2;47;143;83m+" + colorReset + " "
	deleteBadge = "\x1b[1;38;2;168;77;95m-" + colorReset + " "
	updateBadge = "\x1b[1;38;2;58;93;153m~" + colorReset + " "
	noBadge     = "  "
)

// changeBadge returns the badge of a status letter: A (added) or ? (not
// tracked) +, D (deleted) -, any other ~.
func changeBadge(c byte) string {
	switch c {
	case 'A', '?':
		return addBadge
	case 'D':
		return deleteBadge
	}
	return updateBadge
}

// pathChange returns the badge of a path in the list of kind, from its git
// status: porcelain's XY, ?? for a path git status doesn't list.
func pathChange(kind, xy string) string {
	x, y := xy[0], xy[1]
	switch kind {
	case "staged":
		return changeBadge(x)
	case "unstaged":
		if y == ' ' {
			return addBadge
		}
		return changeBadge(y)
	}
	switch {
	case y == 'D':
		return deleteBadge
	case x == 'A':
		return addBadge
	case y == ' ':
		return changeBadge(x)
	}
	return changeBadge(y)
}

// statusOf maps the paths in the output of git status --porcelain -z
// --no-renames to their XY.
func statusOf(out string) map[string]string {
	entries := splitList(out)
	status := make(map[string]string, len(entries))
	for _, e := range entries {
		if len(e) > 3 {
			status[e[3:]] = e[:2]
		}
	}
	return status
}

// savedAt words when a file was last saved, at now (Unix seconds): its
// seconds, or its minutes rounded as git rounds them, ago under an hour, else
// mtime's date and time.
func savedAt(mtime time.Time, now int64) string {
	switch a := now - mtime.Unix(); {
	case a == 1:
		return "1 second ago"
	case a >= 0 && a < 90:
		return strconv.FormatInt(a, 10) + " seconds ago"
	case a >= 0 && a < 3600:
		return strconv.FormatInt((a+30)/60, 10) + " minutes ago"
	}
	return mtime.Format("06-01-02 15:04")
}

// pathRows returns the rows of paths, the list of kind in its order (see the
// top of the file). status is git status's (statusOf), author the user.name,
// saved a path's last save if it is there, now Unix seconds and cols the
// terminal's width.
func pathRows(paths []string, kind string, status map[string]string, author string, saved func(string) (time.Time, bool), now int64, cols int) string {
	width := len(strconv.Itoa(len(paths)))
	var b strings.Builder
	for i, p := range paths {
		xy, listed := status[p]
		if !listed {
			xy = "??"
		}
		by := author
		if mtime, there := saved(p); there {
			if by != "" {
				by += ", "
			}
			by += savedAt(mtime, now)
		}
		pad := max(cols-width-6-utf8.RuneCountInString(p)-utf8.RuneCountInString(by), 1)
		fmt.Fprintf(&b, "%s\x1f%s\x1f%s%s\x1f%*d\x00", p, pathChange(kind, xy), strings.Repeat(" ", pad), by, width, i+1)
	}
	return b.String()
}

// lastSaved returns when the file at p, a symlink itself and not what it
// points to, was last saved, if it is there.
func lastSaved(p string) (time.Time, bool) {
	fi, err := os.Lstat(p)
	if err != nil {
		return time.Time{}, false
	}
	return fi.ModTime(), true
}

// commitFacts is what a commit's row shows: all of it fixed by the commit, so
// that the log cache keeps it under the commit's hash for good.
type commitFacts struct {
	hash    string // the commit's hash, in hex
	abbrev  int    // the length of git's abbreviation of it (%h)
	author  string // %an
	at      int64  // when it was authored, in Unix seconds (%at)
	subject string // %s
	change  byte   // what it does to files: one of the changes below
}

// A commit's change, from its files' statuses (changeFlags), or not known
// yet, for a commit log-fill hasn't diffed.
const (
	changeUnknown byte = iota
	changeNone         // no file: an empty commit, or a merge that brings nothing in
	changeAdd          // it only adds files
	changeDelete       // it only deletes files
	changeUpdate       // anything else
)

// changeBadges are the changes' badges, an unknown one shown as none.
var changeBadges = [...]string{
	changeUnknown: noBadge, changeNone: noBadge,
	changeAdd: addBadge, changeDelete: deleteBadge, changeUpdate: updateBadge,
}

// changeVerbs are the verbs a subject starts with that its change stands for.
var changeVerbs = [...][]string{
	changeAdd: {"Add "}, changeDelete: {"Delete ", "Remove "}, changeUpdate: {"Update "},
}

// changeFlags gathers the statuses of a commit's files, from git log
// --name-status's lines: a status letter, a tab and a path each.
type changeFlags struct{ adds, deletes, others bool }

func (c *changeFlags) add(line string) {
	switch {
	case strings.HasPrefix(line, "A\t"):
		c.adds = true
	case strings.HasPrefix(line, "D\t"):
		c.deletes = true
	case line != "" && line[0] >= 'A' && line[0] <= 'Z':
		c.others = true
	}
}

// change is the commit's change: + if it only adds files, - if it only
// deletes some, ~ otherwise, none for no file.
func (c changeFlags) change() byte {
	switch {
	case c.adds && !c.deletes && !c.others:
		return changeAdd
	case c.deletes && !c.adds && !c.others:
		return changeDelete
	case c.adds || c.deletes || c.others:
		return changeUpdate
	}
	return changeNone
}

// factsFormat is git log's format for a commit's facts: a 0x1e, then its
// hash, abbreviated hash, author, author time and subject, NUL-separated (no
// name or subject holds a NUL). With --name-status, its files' statuses
// follow its line.
const factsFormat = "%x1e%H%x00%h%x00%an%x00%at%x00%s"

// changeArgs have git log diff each commit against its first parent for its
// files' statuses, renames as a deletion and an addition, from the repo root
// whatever diff.relative says, as git log --name-status's lines.
var changeArgs = []string{"--no-renames", "--no-relative", "--diff-merges=first-parent", "--name-status"}

// parseFacts reads a commit's facts from its line in factsFormat, the 0x1e
// gone; a control character in the author or subject becomes a space.
func parseFacts(line string) (commitFacts, bool) {
	f := strings.SplitN(line, "\x00", 5)
	if len(f) != 5 || !strings.HasPrefix(f[0], f[1]) {
		return commitFacts{}, false
	}
	at, err := strconv.ParseInt(f[3], 10, 64)
	if err != nil {
		return commitFacts{}, false
	}
	return commitFacts{hash: f[0], abbrev: len(f[1]), author: printable(f[2]), at: at, subject: printable(f[4])}, true
}

// gitLines runs git with args, input on its stdin (none if nil), and calls
// line with each line of its output as it comes. git buffers its output
// (GIT_FLUSH=0) rather than flush it at each commit, as it does into a pipe.
func gitLines(input []byte, line func(string) error, args ...string) error {
	cmd := exec.Command("git", args...)
	cmd.Env = append(os.Environ(), "GIT_FLUSH=0")
	cmd.Stderr = os.Stderr
	if input != nil {
		cmd.Stdin = strings.NewReader(string(input))
	}
	out, err := cmd.StdoutPipe()
	if err != nil {
		return err
	}
	if err := cmd.Start(); err != nil {
		return err
	}
	r := bufio.NewReaderSize(out, 1<<16)
	var lerr error
	for {
		s, err := r.ReadString('\n')
		if s != "" {
			if lerr = line(strings.TrimSuffix(s, "\n")); lerr != nil {
				break
			}
		}
		if err != nil {
			if !errors.Is(err, io.EOF) {
				lerr = err
			}
			break
		}
	}
	if lerr != nil {
		_ = cmd.Process.Kill()
		_ = cmd.Wait()
		return lerr
	}
	if err := cmd.Wait(); err != nil {
		return fmt.Errorf("git %s: %w", args[0], err)
	}
	return nil
}

// logCommits runs git log with args, whose format is factsFormat, and calls
// commit with each commit's facts: its change too, from the statuses after
// its line, with changes (args then include changeArgs).
func logCommits(input []byte, changes bool, commit func(commitFacts) error, args ...string) error {
	var cur commitFacts
	var flags changeFlags
	have := false
	done := func() error {
		if !have {
			return nil
		}
		if changes {
			cur.change = flags.change()
		}
		have = false
		return commit(cur)
	}
	err := gitLines(input, func(s string) error {
		rest, ok := strings.CutPrefix(s, "\x1e")
		if !ok {
			if changes {
				flags.add(s)
			}
			return nil
		}
		if err := done(); err != nil {
			return err
		}
		if cur, ok = parseFacts(rest); !ok {
			return fmt.Errorf("git log: unreadable line %q", s)
		}
		have, flags = true, changeFlags{}
		return nil
	}, append([]string{"log", "--no-color", "--no-show-signature"}, args...)...)
	if err != nil {
		return err
	}
	return done()
}

// changesOf returns the facts, changes included, of the commits with the
// given hashes, by one git log that diffs each against its first parent.
func changesOf(hashes []string) (map[string]commitFacts, error) {
	got := make(map[string]commitFacts, len(hashes))
	args := append([]string{"--no-walk=unsorted", "--stdin", "--format=" + factsFormat}, changeArgs...)
	err := logCommits([]byte(strings.Join(hashes, "\n")+"\n"), true, func(f commitFacts) error {
		got[f.hash] = f
		return nil
	}, args...)
	return got, err
}

// logPage is how many of the newest commits log-rows lists: more than a
// screen, and about a day of nixpkgs (about 6,000 commits a week).
var logPage = 300

// digits is how many digits n has.
func digits(n int) int { return len(strconv.Itoa(n)) }

// appendDate appends when a commit was authored, at now: how long ago under
// an hour, as git words it (savedAt), else the local date and time.
func appendDate(b []byte, at, now int64) []byte {
	switch a := now - at; {
	case a == 1:
		return append(b, "1 second ago"...)
	case a >= 0 && a < 90:
		return append(strconv.AppendInt(b, a, 10), " seconds ago"...)
	case a >= 0 && a < 3600:
		return append(strconv.AppendInt(b, (a+30)/60, 10), " minutes ago"...)
	}
	return time.Unix(at, 0).AppendFormat(b, "06-01-02 15:04")
}

// shownSubject is f's subject without the verb its change stands for.
func shownSubject(f commitFacts) string {
	if int(f.change) < len(changeVerbs) {
		for _, v := range changeVerbs[f.change] {
			if rest, ok := strings.CutPrefix(f.subject, v); ok {
				return rest
			}
		}
	}
	return f.subject
}

// appendRow appends a commit's row to b (see the top of the file): number n
// of a list whose numbers are width digits wide, for a terminal cols wide,
// at now.
func appendRow(b []byte, f commitFacts, n, width, cols int, now int64) []byte {
	for i := digits(n); i < width; i++ {
		b = append(b, ' ')
	}
	b = strconv.AppendInt(b, int64(n), 10)
	b = append(b, " \x1f"...)
	b = append(b, changeBadges[min(f.change, changeUpdate)]...)
	b = append(b, '\x1f')
	short := f.hash
	if f.abbrev > 0 && f.abbrev < len(short) {
		short = short[:f.abbrev]
	}
	b = append(b, short...)
	b = append(b, "\x1f "...)
	var d [32]byte
	date := appendDate(d[:0], f.at, now)
	room := cols - 8 - width - len(short) - textWidth(f.author) - 2 - len(date)
	b = appendFit(b, shownSubject(f), room)
	b = append(b, " \x1f"...)
	b = append(b, f.author...)
	b = append(b, ", "...)
	return append(b, date...)
}

// writeRows writes the commits' rows, a line each, numbered from 1.
func writeRows(w io.Writer, facts []commitFacts, width, cols int, now int64) error {
	bw := bufio.NewWriterSize(w, 1<<16)
	var b []byte
	for i, f := range facts {
		b = append(appendRow(b[:0], f, i+1, width, cols, now), '\n')
		if _, err := bw.Write(b); err != nil {
			return err
		}
	}
	return bw.Flush()
}

// writeLogPage writes the rows of the newest logPage commits, as git log
// lists them, and reports whether the cache lacks some of HEAD's history.
// Of more commits than that, the numbers are as wide as the history's count
// at the last whole listing.
func writeLogPage(w io.Writer, c *logCache, cols int, now int64) (bool, error) {
	var page []commitFacts
	err := logCommits(nil, false, func(f commitFacts) error {
		page = append(page, f)
		return nil
	}, "-n", strconv.Itoa(logPage+1), "--format="+factsFormat)
	if err != nil {
		return false, err
	}
	width := digits(len(page))
	if len(page) > logPage {
		page = page[:logPage]
		width = max(digits(logPage+1), digits(c.count()))
	}
	var lack []string
	for i := range page {
		if f, ok := c.lookup(page[i].hash); ok && f.change != changeUnknown {
			page[i].change = f.change
		} else {
			lack = append(lack, page[i].hash)
		}
	}
	if len(lack) > 0 {
		got, err := changesOf(lack)
		if err != nil {
			return false, err
		}
		var learnt []commitFacts
		for i := range page {
			if f, ok := got[page[i].hash]; ok && page[i].change == changeUnknown {
				page[i].change = f.change
				learnt = append(learnt, page[i])
			}
		}
		c.remember(learnt)
	}
	if err := writeRows(w, page, width, cols, now); err != nil {
		return false, err
	}
	return c != nil && len(page) > 0 && !c.filled(page[0].hash), nil
}

// allFetchMax is the most commits log-rows --all asks git log for by name
// (--no-walk) when the cache lacks them; lacking more, it has git log walk
// the whole history.
var allFetchMax = 20000

// writeLogAll writes the rows of HEAD's whole history, as git log lists it,
// and keeps its count in the cache. A commit past the page whose change the
// cache lacks shows none, until log-fill has diffed it.
func writeLogAll(w io.Writer, c *logCache, cols int, now int64) error {
	var order []string
	if err := gitLines(nil, func(s string) error {
		order = append(order, s)
		return nil
	}, "rev-list", "HEAD"); err != nil {
		return err
	}
	facts := make([]commitFacts, len(order))
	var lack []int
	for i, h := range order {
		if f, ok := c.lookup(h); ok {
			facts[i] = f
		} else {
			lack = append(lack, i)
		}
	}
	switch {
	case len(lack) > allFetchMax:
		facts = facts[:0]
		err := logCommits(nil, false, func(f commitFacts) error {
			if g, ok := c.lookup(f.hash); ok {
				f.change = g.change
			}
			facts = append(facts, f)
			return nil
		}, "--format="+factsFormat)
		if err != nil {
			return err
		}
	case len(lack) > 0:
		hashes := make([]string, len(lack))
		for j, i := range lack {
			hashes[j] = order[i]
		}
		got := make(map[string]commitFacts, len(hashes))
		err := logCommits([]byte(strings.Join(hashes, "\n")+"\n"), false, func(f commitFacts) error {
			got[f.hash] = f
			return nil
		}, "--no-walk=unsorted", "--stdin", "--format="+factsFormat)
		if err != nil {
			return err
		}
		for _, i := range lack {
			facts[i] = got[order[i]]
			if facts[i].hash == "" {
				facts[i] = commitFacts{hash: order[i], abbrev: 12}
			}
		}
	}
	// The page's rows keep their changes as the picker swaps this list in:
	// those the cache lacks (it can't keep them, or log-fill hasn't reached
	// them) are diffed here, as log-rows diffed them.
	var lackChange []string
	for _, f := range facts[:min(logPage, len(facts))] {
		if f.change == changeUnknown {
			lackChange = append(lackChange, f.hash)
		}
	}
	if len(lackChange) > 0 {
		got, err := changesOf(lackChange)
		if err != nil {
			return err
		}
		var learnt []commitFacts
		for i := range facts[:min(logPage, len(facts))] {
			if f, ok := got[facts[i].hash]; ok && facts[i].change == changeUnknown {
				facts[i].change = f.change
				learnt = append(learnt, facts[i])
			}
		}
		c.remember(learnt)
	}
	if len(order) > 0 {
		c.setCount(order[0], len(order))
	}
	return writeRows(w, facts, digits(len(facts)), cols, now)
}

// writePathRows writes the diff pickers' rows of the list of kind for a
// terminal cols wide, from the repo root.
func writePathRows(w io.Writer, kind string, cols int) error {
	if kind != "staged" && kind != "unstaged" && kind != "changed" {
		return fmt.Errorf("path-rows lists staged, unstaged or changed paths, not %s", kind)
	}
	paths, err := listPaths(runGit, kind, "")
	if err != nil {
		return err
	}
	status, err := runGit("--no-optional-locks", "status", "--porcelain", "-z", "--no-renames", "--untracked-files=no")
	if err != nil {
		return err
	}
	// No user.name (git config fails) leaves the rows no author.
	author := ""
	if out, err := exec.Command("git", "config", "user.name").Output(); err == nil {
		author, _, _ = strings.Cut(string(out), "\n")
	}
	_, err = io.WriteString(w, pathRows(paths, kind, statusOf(status), author, lastSaved, time.Now().Unix(), cols))
	return err
}

// runRows dispatches log-rows, which writes the log picker's rows (of the
// whole history with --all), and path-rows, which writes the diff pickers'
// rows of a kind's list.
func runRows(cmd string, args []string, w io.Writer) error {
	switch cmd {
	case "log-rows":
		all := len(args) > 0 && args[0] == "--all"
		if all {
			args = args[1:]
		}
		if len(args) != 1 {
			return errors.New("usage: git-hunk-pick log-rows [--all] COLUMNS")
		}
		cols, err := strconv.Atoi(args[0])
		if err != nil {
			return fmt.Errorf("log-rows: COLUMNS: %w", err)
		}
		c := openLogCache()
		now := time.Now().Unix()
		if all {
			return writeLogAll(w, c, cols, now)
		}
		fill, err := writeLogPage(w, c, cols, now)
		if err != nil || !fill {
			return err
		}
		// fzf draws once the page's rows end (--sync): end them first.
		if f, ok := w.(*os.File); ok {
			_ = f.Close()
		}
		startFill()
		return nil
	case "path-rows":
		if len(args) != 2 {
			return errors.New("usage: git-hunk-pick path-rows KIND COLUMNS  (from the repo root)")
		}
		cols, err := strconv.Atoi(args[1])
		if err != nil {
			return fmt.Errorf("path-rows: COLUMNS: %w", err)
		}
		return writePathRows(w, args[0], cols)
	}
	return fmt.Errorf("unknown subcommand %q", cmd)
}
