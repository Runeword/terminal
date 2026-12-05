package main

import (
	"crypto/sha1"
	"encoding/hex"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

// testFacts is the facts of a made-up commit i, its hash uniform as git's.
func testFacts(i int) commitFacts {
	h := sha1.Sum([]byte(strconv.Itoa(i)))
	return commitFacts{
		hash:    hex.EncodeToString(h[:]),
		abbrev:  7 + i%3,
		author:  []string{"ann", "bob", "李雷"}[i%3],
		at:      int64(1_700_000_000 + i),
		subject: "subject " + strconv.Itoa(i),
		change:  byte(i % 5),
	}
}

// TestMainRoundTrip writes facts to a main file and finds each again by its
// hash, and no other; a file cut short, of another hash or not one at all,
// is refused.
func TestMainRoundTrip(t *testing.T) {
	path := filepath.Join(t.TempDir(), "main")
	var all []commitFacts
	for i := range 1000 {
		all = append(all, testFacts(i))
	}
	long := testFacts(1000)
	long.subject = strings.Repeat("é", maxSubject) // cut to maxSubject bytes, whole characters
	all = append(all, long)
	if err := writeMain(path, 20, all); err != nil {
		t.Fatal(err)
	}
	m := openMain(path, 20)
	if m == nil {
		t.Fatal("openMain refused the file writeMain wrote")
	}
	defer m.close()
	for _, f := range all {
		key, _ := hex.DecodeString(f.hash)
		r := m.find(key)
		got, ok := m.factsAt(r, f.hash)
		want := f
		want.subject = clip(f.subject, maxSubject)
		if r < 0 || !ok || got != want {
			t.Fatalf("lookup of %s = %+v, %v; want %+v", f.hash, got, ok, want)
		}
	}
	if r := m.find(make([]byte, 20)); r != -1 {
		t.Errorf("find of a hash never written = %d, want -1", r)
	}
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	for name, d := range map[string][]byte{
		"cut short":    data[:len(data)-1],
		"another hash": data, // read for 32-byte hashes below
		"not one":      append([]byte("ghplog99"), data[8:]...),
	} {
		hashLen := 20
		if name == "another hash" {
			hashLen = 32
		}
		if parseMain(d, hashLen) != nil {
			t.Errorf("parseMain took a file %s", name)
		}
	}
	empty := filepath.Join(t.TempDir(), "main")
	if err := writeMain(empty, 20, nil); err != nil {
		t.Fatal(err)
	}
	if m := openMain(empty, 20); m == nil || m.find(make([]byte, 20)) != -1 {
		t.Error("an empty main file isn't one with no commits")
	}
}

// TestJournal reads back the records appended to a journal, a later one for a
// commit replacing an earlier, and stops at a record a crash cut short or
// garbled.
func TestJournal(t *testing.T) {
	path := filepath.Join(t.TempDir(), "journal")
	a, b, c := testFacts(1), testFacts(2), testFacts(3)
	newer := a
	newer.change = changeAdd
	var data []byte
	for _, f := range []commitFacts{a, b, newer} {
		data = appendJournalRecord(data, f, 20)
	}
	whole := len(data)
	data = appendJournalRecord(data, c, 20)
	for _, tt := range []struct {
		name string
		data []byte
		want []commitFacts
	}{
		{"whole", data, []commitFacts{newer, b, c}},
		{"the last record cut short", data[:len(data)-3], []commitFacts{newer, b}},
		{"the last record garbled", append(append([]byte{}, data[:whole+10]...), append([]byte{'x'}, data[whole+11:]...)...), []commitFacts{newer, b}},
	} {
		t.Run(tt.name, func(t *testing.T) {
			if err := os.WriteFile(path, tt.data, 0o600); err != nil {
				t.Fatal(err)
			}
			got := readJournal(path, 20)
			if len(got) != len(tt.want) {
				t.Fatalf("read %d records, want %d", len(got), len(tt.want))
			}
			for _, f := range tt.want {
				key, _ := hex.DecodeString(f.hash)
				if got[string(key)] != f {
					t.Errorf("record of %s = %+v, want %+v", f.hash, got[string(key)], f)
				}
			}
		})
	}
	if readJournal(filepath.Join(t.TempDir(), "none"), 20) != nil {
		t.Error("a missing journal has records")
	}
}

// TestFold folds main, the journal and fresh facts into a new main: facts
// that know a change win over facts that don't, else the newest win, and the
// journal is emptied.
func TestFold(t *testing.T) {
	c := &logCache{dir: t.TempDir(), hashLen: 20}
	a, b, k, d := testFacts(1), testFacts(2), testFacts(3), testFacts(4)
	a.change, b.change, k.change, d.change = changeUnknown, changeAdd, changeUpdate, changeUnknown
	if err := writeMain(filepath.Join(c.dir, "main"), 20, []commitFacts{a, b}); err != nil {
		t.Fatal(err)
	}
	c.load()
	known := a
	known.change = changeDelete
	c.remember([]commitFacts{known, k})
	blind := b
	blind.change = changeUnknown
	if err := c.fold([]commitFacts{blind, d}); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(c.dir, "journal")); !os.IsNotExist(err) {
		t.Errorf("the journal is still there after the fold (%v)", err)
	}
	if c.main == nil || c.main.count != 4 || len(c.journal) != 0 {
		t.Fatalf("after the fold: main %v, journal %d records; want 4 records in main", c.main, len(c.journal))
	}
	for _, want := range []commitFacts{known, b, k, d} {
		if got, ok := c.lookup(want.hash); !ok || got != want {
			t.Errorf("lookup of %s = %+v, %v; want %+v", want.hash, got, ok, want)
		}
	}
}

// TestTips keeps the newest tips first, each once and at most maxTips of
// them, and none while the cache holds no facts.
func TestTips(t *testing.T) {
	c := &logCache{dir: t.TempDir(), hashLen: 20}
	c.addTip(testFacts(1).hash)
	if c.tips() != nil {
		t.Error("a cache holding no facts has tips")
	}
	c.remember([]commitFacts{testFacts(0)})
	for i := 1; i <= maxTips+2; i++ {
		c.addTip(testFacts(i).hash)
	}
	c.addTip(testFacts(5).hash)
	tips := c.tips()
	if len(tips) != maxTips || tips[0] != testFacts(5).hash || tips[1] != testFacts(maxTips+2).hash {
		t.Errorf("tips = %q, want %d of them, %s first", tips, maxTips, testFacts(5).hash)
	}
	if !c.filled(testFacts(5).hash) || c.filled(testFacts(1).hash) {
		t.Error("filled doesn't say which commits are tips")
	}
	if c.count() != 0 {
		t.Errorf("count without one = %d, want 0", c.count())
	}
	c.setCount(testFacts(5).hash, 1234)
	if c.count() != 1234 {
		t.Errorf("count = %d, want 1234", c.count())
	}
}

// TestLogCacheRealGit lists a real repo's commits through the cache: a page
// cut short, the whole history listing the same commits, those past the page
// without a change until log-fill has diffed every commit (a merge against
// its first parent), then as without a cache, and a commit made since diffed
// at once. A shallow clone, a repo with a replace ref, or "off" get no cache.
func TestLogCacheRealGit(t *testing.T) {
	repo := t.TempDir()
	for k, v := range map[string]string{
		"HOME": repo, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null",
		"GIT_AUTHOR_NAME": "ann", "GIT_COMMITTER_NAME": "ann",
		"GIT_AUTHOR_EMAIL": "a@x", "GIT_COMMITTER_EMAIL": "a@x",
		"GIT_HUNK_PICK_LOG_FILL": "0", "GIT_HUNK_PICK_LOG_CACHE": "",
	} {
		t.Setenv(k, v)
	}
	cwd, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chdir(cwd) })
	if err := os.Chdir(repo); err != nil {
		t.Fatal(err)
	}
	git := func(args ...string) string {
		t.Helper()
		out, err := runGit(args...)
		if err != nil {
			t.Fatalf("git %s: %v", strings.Join(args, " "), err)
		}
		return strings.TrimSpace(out)
	}
	at := int64(1_700_000_000)
	commit := func(msg string, files ...string) {
		t.Helper()
		for _, f := range files {
			if err := os.WriteFile(filepath.Join(repo, f), []byte(msg), 0o600); err != nil {
				t.Fatal(err)
			}
		}
		at += 100
		date := "@" + strconv.FormatInt(at, 10)
		t.Setenv("GIT_AUTHOR_DATE", date)
		t.Setenv("GIT_COMMITTER_DATE", date)
		git("add", "-A")
		git("commit", "-q", "--allow-empty", "-m", msg)
	}
	git("init", "-q", "-b", "main")
	commit("Add a", "a")
	commit("Add b", "b")
	git("checkout", "-q", "-b", "side")
	commit("Add c", "c")
	git("checkout", "-q", "main")
	commit("Update a", "a")
	at += 100
	t.Setenv("GIT_AUTHOR_DATE", "@"+strconv.FormatInt(at, 10))
	t.Setenv("GIT_COMMITTER_DATE", "@"+strconv.FormatInt(at, 10))
	git("merge", "-q", "--no-ff", "-m", "Merge side", "side")
	commit("Empty")
	const cols = 60
	rows := func(args ...string) []string {
		t.Helper()
		var b strings.Builder
		if err := runRows("log-rows", append(args, strconv.Itoa(cols)), &b); err != nil {
			t.Fatal(err)
		}
		return strings.Split(strings.TrimSuffix(b.String(), "\n"), "\n")
	}
	field := func(row string, i int) string { return strings.Split(row, "\x1f")[i] }

	t.Setenv("GIT_HUNK_PICK_LOG_CACHE", "off")
	want := rows("--all")
	t.Setenv("GIT_HUNK_PICK_LOG_CACHE", "")
	if len(want) != 6 || field(want[1], 1) != addBadge || field(want[0], 1) != noBadge {
		t.Fatalf("the whole history without a cache = %q, want 6 rows, the merge adding c, the newest empty", want)
	}
	for _, r := range want {
		if w := shownWidth(r, true); w != cols-3 {
			t.Errorf("row %q is %d columns wide, want %d", r, w, cols-3)
		}
	}

	defer func(n int) { logPage = n }(logPage)
	logPage = 2
	page := rows()
	if len(page) != 2 || field(page[0], 0) != "1 " || field(page[1], 2) != field(want[1], 2) {
		t.Errorf("the page = %q, want the 2 newest commits, numbered as wide as 3 (no count known)", page)
	}
	c := openLogCache()
	if c == nil || len(c.journal) != 2 || c.filled(git("rev-parse", "HEAD")) {
		t.Fatalf("after the page: cache %v; want its 2 commits in the journal, HEAD not filled", c)
	}
	part := rows("--all")
	if len(part) != len(want) {
		t.Fatalf("the whole history from a cache holding 2 commits = %q, want %d rows", part, len(want))
	}
	for i := range want {
		badge := field(want[i], 1)
		if i >= logPage {
			badge = noBadge // past the page, not diffed until log-fill runs
		}
		if field(part[i], 2) != field(want[i], 2) || field(part[i], 1) != badge {
			t.Errorf("row %d of the whole history from a cache holding 2 commits = %q, want %s's, badge %q", i+1, part[i], field(want[i], 2), badge)
		}
	}
	if c.count() != 6 {
		t.Errorf("count after --all = %d, want 6", c.count())
	}

	defer func(n int) { journalMax = n }(journalMax)
	journalMax = 3 // so that log-fill folds the journal into main
	if err := c.fill(0); err != nil {
		t.Fatal(err)
	}
	c = openLogCache()
	if c.main == nil || c.main.count != 6 || !c.filled(git("rev-parse", "HEAD")) {
		t.Fatalf("after log-fill: main %v; want all 6 commits in it, HEAD filled", c.main)
	}
	for _, r := range want {
		h := git("rev-parse", field(r, 2))
		if f, ok := c.lookup(h); !ok || f.change == changeUnknown || changeBadges[f.change] != field(r, 1) {
			t.Errorf("the cache's facts of %s = %+v, %v; want its change, %q", h, f, ok, field(r, 1))
		}
	}
	if got := rows("--all"); strings.Join(got, "\n") != strings.Join(want, "\n") {
		t.Errorf("the whole history from the filled cache =\n%q\nwant\n%q", got, want)
	}

	commit("Add d", "d")
	page = rows()
	var b strings.Builder
	fill, err := writeLogPage(&b, openLogCache(), cols, time.Now().Unix())
	if err != nil || !fill || field(page[0], 1) != addBadge || field(page[0], 0) != "1 " {
		t.Errorf("a commit since: page %q, fill %v, %v; want it diffed at once, + shown, numbers as wide as 6, a fill wanted", page, fill, err)
	}

	t.Setenv("GIT_HUNK_PICK_LOG_CACHE", "off")
	if openLogCache() != nil {
		t.Error("GIT_HUNK_PICK_LOG_CACHE=off still opens the cache")
	}
	t.Setenv("GIT_HUNK_PICK_LOG_CACHE", "")
	git("replace", git("rev-parse", "HEAD~1"), git("rev-parse", "HEAD~2"))
	if openLogCache() != nil {
		t.Error("a repo with a replace ref gets a cache")
	}
	git("replace", "-d", git("rev-parse", "HEAD~1"))
	shallow := filepath.Join(t.TempDir(), "shallow")
	git("clone", "-q", "--depth", "1", "file://"+repo, shallow)
	if err := os.Chdir(shallow); err != nil {
		t.Fatal(err)
	}
	if openLogCache() != nil {
		t.Error("a shallow clone gets a cache")
	}
}
