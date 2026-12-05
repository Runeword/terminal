package main

// The log cache keeps each commit's facts (commitFacts) under its hash, in the
// repository's git directory, so that the log picker need not ask git for
// them again: the commit's change, which takes a tree diff (git keeps nothing
// that says whether a commit added or deleted files), and the hash, author,
// date and subject its row shows, which git log takes 12 s to read for the
// 1.13M commits of nixpkgs. A commit's hash covers its tree and its parents,
// so its facts never change and nothing ever needs invalidating; what does
// change (a row's number, its padding, "minutes ago") is never kept, but laid
// out at each listing.
//
// The cache is a directory, hunk-pick-log in git rev-parse --git-common-dir
// (GIT_HUNK_PICK_LOG_CACHE names another, or "off" for none):
//
//   - main: the facts of every commit log-fill (logfill.go) has seen, written
//     whole and never changed after: a header, the hashes, a fixed-size record
//     each, the authors (each name once), an open-addressing table from a
//     hash to its record, and the names' and subjects' bytes. A reader maps it
//     in and finds a commit in a probe or two, without reading the rest.
//   - journal: facts learnt since, each record appended whole by one write
//     (O_APPEND), with its length and a checksum, so that a record a crash cut
//     short is dropped, not misread. log-fill folds it into a new main once it
//     outgrows journalMax records, since every listing reads all of it.
//   - tips: commits whose whole history the cache holds, the newest first.
//   - count: a commit, and how many commits its history held at the last
//     whole listing.
//
// A repository whose history git rewrites as it reads it (replace refs,
// grafts) or cuts short (a shallow clone) gets no cache, as it gets no
// commit-graph from git, since there a hash no longer fixes what a commit's
// parents are. The cache is never essential: a listing that can't read or
// write it computes what it lacks, as it would without one.

import (
	"bufio"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"fmt"
	"hash/crc32"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
)

const (
	mainMagic  = "ghplog01"
	headerSize = 40   // magic, then hash length, count, slots, authors and heap length, then 12 bytes kept
	recordSize = 20   // time (8), author (4), subject offset (4) and length (2), abbreviation length (1), change (1)
	authorSize = 6    // offset (4) and length (2)
	maxSubject = 1024 // the bytes of a subject kept: more than any row shows
	maxTips    = 8
)

// journalMax is the journal records past which log-fill folds them into
// main.
var journalMax = 10000

var le = binary.LittleEndian

// logCache is a repository's log cache, as one listing reads it.
type logCache struct {
	dir     string
	hashLen int
	main    *mainTable             // nil without one
	journal map[string]commitFacts // by the hash's bytes
}

// openLogCache opens the current repository's log cache, making its
// directory if need be, or returns nil where there is none to use.
func openLogCache() *logCache {
	dir := os.Getenv("GIT_HUNK_PICK_LOG_CACHE")
	if dir == "off" {
		return nil
	}
	// One git call: the git directory, the hash, whether the clone is
	// shallow, then a line per replace ref.
	out, err := exec.Command("git", "rev-parse", "--git-common-dir", "--show-object-format", "--is-shallow-repository", "--glob=refs/replace").Output()
	if err != nil {
		return nil
	}
	f := strings.Split(strings.TrimSuffix(string(out), "\n"), "\n")
	if len(f) != 3 || f[2] != "false" {
		return nil
	}
	hashLen := map[string]int{"sha1": 20, "sha256": 32}[f[1]]
	if hashLen == 0 {
		return nil
	}
	if _, err := os.Stat(filepath.Join(f[0], "info", "grafts")); err == nil {
		return nil
	}
	if dir == "" {
		dir = filepath.Join(f[0], "hunk-pick-log")
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil
	}
	c := &logCache{dir: dir, hashLen: hashLen}
	c.load()
	return c
}

// load reads main and the journal as they are now.
func (c *logCache) load() {
	if c.main != nil {
		c.main.close()
	}
	c.main = openMain(filepath.Join(c.dir, "main"), c.hashLen)
	c.journal = readJournal(filepath.Join(c.dir, "journal"), c.hashLen)
}

// keyOf is the bytes of a hash given in hex, as the cache keys it.
func (c *logCache) keyOf(hexHash string) (key [32]byte, ok bool) {
	return key, decodeHex(key[:c.hashLen], hexHash)
}

// lookup returns the facts the cache holds for the commit whose hash is
// hexHash, the journal's being the newest.
func (c *logCache) lookup(hexHash string) (commitFacts, bool) {
	if c == nil {
		return commitFacts{}, false
	}
	key, ok := c.keyOf(hexHash)
	if !ok {
		return commitFacts{}, false
	}
	if f, ok := c.journal[string(key[:c.hashLen])]; ok {
		return f, true
	}
	if c.main != nil {
		if r := c.main.find(key[:c.hashLen]); r >= 0 {
			return c.main.factsAt(r, hexHash)
		}
	}
	return commitFacts{}, false
}

// remember appends the facts to the journal, all in one write; a cache it
// can't write to keeps nothing.
func (c *logCache) remember(facts []commitFacts) {
	if c == nil || len(facts) == 0 {
		return
	}
	var b []byte
	for _, f := range facts {
		b = appendJournalRecord(b, f, c.hashLen)
	}
	file, err := os.OpenFile(filepath.Join(c.dir, "journal"), os.O_WRONLY|os.O_APPEND|os.O_CREATE, 0o644)
	if err != nil {
		return
	}
	_, _ = file.Write(b)
	_ = file.Close()
	if c.journal == nil {
		c.journal = map[string]commitFacts{}
	}
	for _, f := range facts {
		if key, ok := c.keyOf(f.hash); ok {
			c.journal[string(key[:c.hashLen])] = f
		}
	}
}

// keep keeps the facts: in the journal while it stays small, else folded
// with it into a new main.
func (c *logCache) keep(facts []commitFacts) error {
	if len(facts) == 0 {
		return nil
	}
	if len(c.journal)+len(facts) <= journalMax {
		c.remember(facts)
		return nil
	}
	return c.fold(facts)
}

// fold writes a new main of the facts main and the journal hold, and of
// fresh, and empties the journal. Facts that know a commit's change win over
// facts that don't; else the newest win. The journal is taken aside first, so
// that log-rows appends what it learns meanwhile to a new one; a record it
// appends to the old one after fold read it is lost, and found again.
func (c *logCache) fold(fresh []commitFacts) error {
	jpath := filepath.Join(c.dir, "journal")
	aside := jpath + ".fold"
	leftover := readJournal(aside, c.hashLen) // a fold cut short
	if err := os.Rename(jpath, aside); err != nil && !errors.Is(err, fs.ErrNotExist) {
		return err
	}
	all, at := c.main.all()
	put := func(f commitFacts) {
		if i, ok := at[f.hash]; ok {
			if f.change != changeUnknown || all[i].change == changeUnknown {
				all[i] = f
			}
			return
		}
		at[f.hash] = len(all)
		all = append(all, f)
	}
	for _, m := range []map[string]commitFacts{leftover, readJournal(aside, c.hashLen)} {
		for _, f := range m {
			put(f)
		}
	}
	for _, f := range fresh {
		put(f)
	}
	if err := writeMain(filepath.Join(c.dir, "main"), c.hashLen, all); err != nil {
		return err
	}
	_ = os.Remove(aside)
	c.load()
	return nil
}

// tips returns the commits whose whole history the cache holds: none while
// it holds no facts at all (main and the journal deleted).
func (c *logCache) tips() []string {
	if c.main == nil && len(c.journal) == 0 {
		return nil
	}
	data, err := os.ReadFile(filepath.Join(c.dir, "tips"))
	if err != nil {
		return nil
	}
	var tips []string
	for _, t := range strings.Fields(string(data)) {
		if _, ok := c.keyOf(t); ok {
			tips = append(tips, t)
		}
	}
	return tips
}

// filled reports whether the cache holds the whole history of head.
func (c *logCache) filled(head string) bool {
	for _, t := range c.tips() {
		if t == head {
			return true
		}
	}
	return false
}

// addTip records that the cache holds the whole history of head.
func (c *logCache) addTip(head string) {
	tips := []string{head}
	for _, t := range c.tips() {
		if t != head && len(tips) < maxTips {
			tips = append(tips, t)
		}
	}
	_ = writeFileAtomic(filepath.Join(c.dir, "tips"), []byte(strings.Join(tips, "\n")+"\n"))
}

// count returns how many commits the history held at the last whole
// listing, or 0.
func (c *logCache) count() int {
	if c == nil {
		return 0
	}
	data, err := os.ReadFile(filepath.Join(c.dir, "count"))
	if err != nil {
		return 0
	}
	f := strings.Fields(string(data))
	if len(f) != 2 {
		return 0
	}
	n, _ := strconv.Atoi(f[1])
	return n
}

// setCount records that head's history holds n commits.
func (c *logCache) setCount(head string, n int) {
	if c == nil {
		return
	}
	_ = writeFileAtomic(filepath.Join(c.dir, "count"), []byte(head+" "+strconv.Itoa(n)+"\n"))
}

// lockFill takes the cache's fill lock, without waiting: false while another
// log-fill holds it.
func (c *logCache) lockFill() (unlock func(), ok bool) {
	f, err := os.OpenFile(filepath.Join(c.dir, "fill.lock"), os.O_RDWR|os.O_CREATE, 0o644)
	if err != nil {
		return nil, false
	}
	if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		_ = f.Close()
		return nil, false
	}
	return func() { _ = f.Close() }, true
}

// writeFileAtomic writes data to path by way of a file renamed over it, so
// that no reader sees it half written.
func writeFileAtomic(path string, data []byte) error {
	tmp, err := os.CreateTemp(filepath.Dir(path), "."+filepath.Base(path)+"-*")
	if err != nil {
		return err
	}
	_, err = tmp.Write(data)
	if cerr := tmp.Close(); err == nil {
		err = cerr
	}
	if err == nil {
		err = os.Rename(tmp.Name(), path)
	}
	if err != nil {
		_ = os.Remove(tmp.Name())
	}
	return err
}

// decodeHex decodes the hex string s into dst, which it must exactly fill.
func decodeHex(dst []byte, s string) bool {
	if len(s) != 2*len(dst) {
		return false
	}
	nibble := func(c byte) (byte, bool) {
		switch {
		case c >= '0' && c <= '9':
			return c - '0', true
		case c >= 'a' && c <= 'f':
			return c - 'a' + 10, true
		}
		return 0, false
	}
	for i := range dst {
		hi, ok1 := nibble(s[2*i])
		lo, ok2 := nibble(s[2*i+1])
		if !ok1 || !ok2 {
			return false
		}
		dst[i] = hi<<4 | lo
	}
	return true
}

// appendJournalRecord appends to b the journal's record of f: its payload's
// length, the payload (hash, time, abbreviation length, change, then the
// author and the subject, each after its length) and its CRC-32.
func appendJournalRecord(b []byte, f commitFacts, hashLen int) []byte {
	var key [32]byte
	if !decodeHex(key[:hashLen], f.hash) || f.abbrev > 2*hashLen {
		return b
	}
	author, subject := clip(f.author, 0xffff), clip(f.subject, maxSubject)
	p := make([]byte, 0, hashLen+14+len(author)+len(subject))
	p = append(p, key[:hashLen]...)
	p = le.AppendUint64(p, uint64(f.at))
	p = append(p, byte(f.abbrev), f.change)
	p = le.AppendUint16(p, uint16(len(author)))
	p = append(p, author...)
	p = le.AppendUint16(p, uint16(len(subject)))
	p = append(p, subject...)
	b = le.AppendUint32(b, uint32(len(p)))
	b = append(b, p...)
	return le.AppendUint32(b, crc32.ChecksumIEEE(p))
}

// readJournal returns the facts in the journal at path, by the hash's bytes,
// a later record for a commit replacing an earlier one. It stops at the first
// record it can't read whole: one a crash cut short.
func readJournal(path string, hashLen int) map[string]commitFacts {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil
	}
	m := map[string]commitFacts{}
	for len(data) >= 8 {
		n := int(le.Uint32(data))
		if n < hashLen+14 || n > len(data)-8 {
			break
		}
		p := data[4 : 4+n]
		if le.Uint32(data[4+n:]) != crc32.ChecksumIEEE(p) {
			break
		}
		data = data[8+n:]
		f, ok := journalFacts(p, hashLen)
		if !ok {
			break
		}
		m[string(p[:hashLen])] = f
	}
	return m
}

// journalFacts reads the facts in a journal record's payload.
func journalFacts(p []byte, hashLen int) (commitFacts, bool) {
	f := commitFacts{
		hash:   hex.EncodeToString(p[:hashLen]),
		at:     int64(le.Uint64(p[hashLen:])),
		abbrev: int(p[hashLen+8]),
		change: p[hashLen+9],
	}
	rest := p[hashLen+10:]
	str := func() (string, bool) {
		if len(rest) < 2 {
			return "", false
		}
		n := int(le.Uint16(rest))
		if len(rest) < 2+n {
			return "", false
		}
		s := string(rest[2 : 2+n])
		rest = rest[2+n:]
		return s, true
	}
	var ok1, ok2 bool
	f.author, ok1 = str()
	f.subject, ok2 = str()
	return f, ok1 && ok2 && len(rest) == 0 && f.valid(hashLen)
}

// valid reports whether facts read from the cache can be shown.
func (f commitFacts) valid(hashLen int) bool {
	return f.abbrev >= 4 && f.abbrev <= 2*hashLen && f.change <= changeUpdate
}

// mainTable is a main file as mapped in: its sections, in file order.
type mainTable struct {
	data                  []byte // the mapping, unmapped by close
	hashLen, count        int
	hashes, recs, authors []byte
	table, heap           []byte
	names                 []string // the authors, decoded once each
}

// openMain maps in the main file at path, or returns nil if there is none
// or it isn't one for hashes of hashLen bytes.
func openMain(path string, hashLen int) *mainTable {
	f, err := os.Open(path)
	if err != nil {
		return nil
	}
	defer func() { _ = f.Close() }() // the mapping outlives the file
	fi, err := f.Stat()
	if err != nil || fi.Size() < headerSize || fi.Size() > 1<<36 {
		return nil
	}
	data, err := syscall.Mmap(int(f.Fd()), 0, int(fi.Size()), syscall.PROT_READ, syscall.MAP_SHARED)
	if err != nil {
		return nil
	}
	t := parseMain(data, hashLen)
	if t == nil {
		_ = syscall.Munmap(data)
		return nil
	}
	t.data = data
	return t
}

// close unmaps the file.
func (t *mainTable) close() {
	if t != nil && t.data != nil {
		_ = syscall.Munmap(t.data)
		t.data = nil
	}
}

// parseMain reads a main file's sections out of data, or returns nil if it
// isn't one, for hashes of hashLen bytes, of exactly that size.
func parseMain(data []byte, hashLen int) *mainTable {
	if len(data) < headerSize || string(data[:8]) != mainMagic || int(le.Uint32(data[8:])) != hashLen {
		return nil
	}
	count, slots := int(le.Uint32(data[12:])), int(le.Uint32(data[16:]))
	authors, heapLen := int(le.Uint32(data[20:])), int(le.Uint32(data[24:]))
	if slots == 0 || slots&(slots-1) != 0 || slots <= count {
		return nil
	}
	sizes := []int{count * hashLen, count * recordSize, authors * authorSize, slots * 4, heapLen}
	total := headerSize
	for _, s := range sizes {
		total += s
	}
	if total != len(data) {
		return nil
	}
	t := &mainTable{hashLen: hashLen, count: count, names: make([]string, authors)}
	off := headerSize
	next := func(n int) []byte {
		b := data[off : off+n]
		off += n
		return b
	}
	t.hashes, t.recs, t.authors, t.table, t.heap = next(sizes[0]), next(sizes[1]), next(sizes[2]), next(sizes[3]), next(sizes[4])
	return t
}

// slot is where key's search starts in a table of slots slots (a power of
// two): its first eight bytes, which a hash makes uniform.
func slot(key []byte, slots int) int {
	return int(le.Uint64(key[:8]) & uint64(slots-1))
}

// find returns the index of key's record, or -1.
func (t *mainTable) find(key []byte) int {
	slots := len(t.table) / 4
	for i := slot(key, slots); ; i = (i + 1) & (slots - 1) {
		v := int(le.Uint32(t.table[4*i:]))
		if v == 0 || v > t.count {
			return -1
		}
		r := v - 1
		if string(t.hashes[r*t.hashLen:(r+1)*t.hashLen]) == string(key) {
			return r
		}
	}
}

// factsAt returns the facts of record r, whose hash is hexHash.
func (t *mainTable) factsAt(r int, hexHash string) (commitFacts, bool) {
	rec := t.recs[r*recordSize : (r+1)*recordSize]
	name, ok := t.name(int(le.Uint32(rec[8:])))
	so, sl := int(le.Uint32(rec[12:])), int(le.Uint16(rec[16:]))
	if !ok || so+sl > len(t.heap) {
		return commitFacts{}, false
	}
	f := commitFacts{
		hash:    hexHash,
		abbrev:  int(rec[18]),
		author:  name,
		at:      int64(le.Uint64(rec)),
		subject: string(t.heap[so : so+sl]),
		change:  rec[19],
	}
	return f, f.valid(t.hashLen)
}

// name returns author i.
func (t *mainTable) name(i int) (string, bool) {
	if i < 0 || i >= len(t.names) {
		return "", false
	}
	if t.names[i] == "" {
		a := t.authors[i*authorSize:]
		off, n := int(le.Uint32(a)), int(le.Uint16(a[4:]))
		if off+n > len(t.heap) {
			return "", false
		}
		t.names[i] = string(t.heap[off : off+n])
	}
	return t.names[i], true
}

// all returns every record's facts, and their indices by hash.
func (t *mainTable) all() ([]commitFacts, map[string]int) {
	at := map[string]int{}
	if t == nil {
		return nil, at
	}
	all := make([]commitFacts, 0, t.count)
	for r := 0; r < t.count; r++ {
		h := hex.EncodeToString(t.hashes[r*t.hashLen : (r+1)*t.hashLen])
		if f, ok := t.factsAt(r, h); ok {
			at[h] = len(all)
			all = append(all, f)
		}
	}
	return all, at
}

// writeMain writes the facts to path as a main file, by way of a file
// renamed over it: the table has twice as many slots as records at least,
// so that a search ends within a probe or two.
func writeMain(path string, hashLen int, all []commitFacts) error {
	slots := 16
	for slots < 2*len(all)+1 {
		slots <<= 1
	}
	keys := make([]byte, len(all)*hashLen)
	table := make([]uint32, slots)
	for i, f := range all {
		k := keys[i*hashLen : (i+1)*hashLen]
		if !decodeHex(k, f.hash) {
			return fmt.Errorf("log cache: bad hash %q", f.hash)
		}
		j := slot(k, slots)
		for table[j] != 0 {
			j = (j + 1) & (slots - 1)
		}
		table[j] = uint32(i + 1)
	}
	index := map[string]uint32{}
	var names []string
	authorOf := make([]uint32, len(all))
	for i, f := range all {
		a := clip(f.author, 0xffff)
		n, ok := index[a]
		if !ok {
			n = uint32(len(names))
			index[a] = n
			names = append(names, a)
		}
		authorOf[i] = n
	}
	heapLen := 0
	for _, a := range names {
		heapLen += len(a)
	}
	for _, f := range all {
		heapLen += len(clip(f.subject, maxSubject))
	}

	tmp, err := os.CreateTemp(filepath.Dir(path), ".main-*")
	if err != nil {
		return err
	}
	defer func() { _ = os.Remove(tmp.Name()) }() // a no-op once renamed
	w := bufio.NewWriterSize(tmp, 1<<20)
	h := make([]byte, headerSize)
	copy(h, mainMagic)
	for i, v := range []int{hashLen, len(all), slots, len(names), heapLen} {
		le.PutUint32(h[8+4*i:], uint32(v))
	}
	_, _ = w.Write(h)
	_, _ = w.Write(keys)
	off := 0
	for _, a := range names {
		off += len(a)
	}
	var rec [recordSize]byte
	for i, f := range all {
		s := clip(f.subject, maxSubject)
		le.PutUint64(rec[0:], uint64(f.at))
		le.PutUint32(rec[8:], authorOf[i])
		le.PutUint32(rec[12:], uint32(off))
		le.PutUint16(rec[16:], uint16(len(s)))
		rec[18], rec[19] = byte(f.abbrev), f.change
		_, _ = w.Write(rec[:])
		off += len(s)
	}
	var ent [authorSize]byte
	off = 0
	for _, a := range names {
		le.PutUint32(ent[0:], uint32(off))
		le.PutUint16(ent[4:], uint16(len(a)))
		_, _ = w.Write(ent[:])
		off += len(a)
	}
	var v [4]byte
	for _, s := range table {
		le.PutUint32(v[:], s)
		_, _ = w.Write(v[:])
	}
	for _, a := range names {
		_, _ = w.WriteString(a)
	}
	for _, f := range all {
		_, _ = w.WriteString(clip(f.subject, maxSubject))
	}
	err = w.Flush()
	if cerr := tmp.Close(); err == nil {
		err = cerr
	}
	if err != nil {
		return err
	}
	return os.Rename(tmp.Name(), path)
}
