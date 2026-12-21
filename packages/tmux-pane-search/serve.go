package main

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"log"
	"math"
	"net"
	"os"
	"os/signal"
	"runtime"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

// The daemon: it keeps what the search knows of every pane in memory, the
// vectors too (stored vectors give back much of their text: Morris et al.,
// Text Embeddings Reveal (Almost) As Much As Text, 2023), and answers each
// keystroke over a socket beside the tmux server's. Once a second it lists
// the panes, one tmux call, and reads again the lines of those whose output
// changed. Its indexer embeds what has no vector yet, a pane's card first,
// then its chunks newest first, the panes with the latest output first: a
// chunk once the next one has begun, the last one once its pane has been
// quiet for a while. The indexer runs on a thread of its own at the lowest
// priority, on the efficiency cores where there are some; a search embeds
// its query on its own thread, so typing never waits on the indexer.
const (
	pollEvery   = time.Second
	quietFor    = 3 * time.Second
	batchSize   = 8
	maxFailures = 3
	qcacheSize  = 64
	maxShift    = 400
	contextRows = 6
)

type server struct {
	tmux     tmuxClient
	emb      *embedder // nil: keyword ranking only
	modelErr error
	picks    *pickLog
	branches branches
	now      func() time.Time
	wake     chan struct{}

	mu       sync.RWMutex
	panes    map[string]*pane
	order    []*pane
	corpus   corpus
	vectors  map[string][]float32
	alpha    float64
	alphaMod time.Time

	qmu    sync.Mutex
	qcache map[string][]float32
	qorder []string
}

// daemonSocket is where the daemon of a tmux server listens: beside the
// server's own socket, so in a directory only its user can enter.
func daemonSocket(tc tmuxClient) (string, error) {
	sock := tc.socket
	if sock == "" {
		if env := os.Getenv("TMUX"); env != "" {
			sock, _, _ = strings.Cut(env, ",")
		}
	}
	if sock == "" {
		out, err := tc.run("display", "-p", "#{socket_path}")
		if err != nil {
			return "", err
		}
		sock = strings.TrimSpace(string(out))
	}
	return sock + ".pane-search", nil
}

func serveMain(tc tmuxClient) error {
	sock, err := daemonSocket(tc)
	if err != nil {
		return err
	}
	if c, err := net.DialTimeout("unix", sock, time.Second); err == nil {
		_ = c.Close()
		return nil // one is running already
	}
	_ = os.Remove(sock)
	out, err := tc.run("display", "-p", "#{socket_path}:#{pid}")
	if err != nil {
		return err
	}
	picks, err := openPickLog(stateDir()+"/picks.jsonl", strings.TrimSpace(string(out)))
	if err != nil {
		return err
	}
	s := &server{
		tmux: tc, picks: picks, now: time.Now, wake: make(chan struct{}, 1),
		panes: map[string]*pane{}, vectors: map[string][]float32{},
		alpha: defaultAlpha, qcache: map[string][]float32{},
	}
	s.emb, s.modelErr = newEmbedder(modelDir, ortLibrary)
	if s.modelErr != nil {
		log.Printf("keyword ranking only: %v", s.modelErr)
	}
	s.reloadAlpha()
	if err := s.poll(); err != nil {
		return err
	}
	ln, err := net.Listen("unix", sock)
	if err != nil {
		return err
	}
	defer func() { _ = os.Remove(sock) }()
	if err := os.Chmod(sock, 0o600); err != nil {
		return err
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	var wg sync.WaitGroup
	wg.Add(2)
	go func() { defer wg.Done(); s.pollLoop(ctx, cancel) }()
	go func() { defer wg.Done(); s.indexLoop(ctx) }()
	go func() { <-ctx.Done(); _ = ln.Close() }()
	for {
		conn, err := ln.Accept()
		if err != nil {
			if ctx.Err() != nil {
				break
			}
			continue
		}
		go s.handle(conn)
	}
	wg.Wait()
	return nil
}

// pollLoop polls until the tmux server is gone (its listing failed
// maxFailures times running) or the daemon is told to stop.
func (s *server) pollLoop(ctx context.Context, cancel context.CancelFunc) {
	t := time.NewTicker(pollEvery)
	defer t.Stop()
	failures := 0
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
		if err := s.poll(); err != nil {
			if failures++; failures >= maxFailures {
				cancel()
				return
			}
			continue
		}
		failures = 0
		s.reloadAlpha()
	}
}

func (s *server) reloadAlpha() {
	fi, err := os.Stat(alphaPath())
	if err != nil {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if fi.ModTime().Equal(s.alphaMod) {
		return
	}
	s.alphaMod = fi.ModTime()
	s.alpha = loadAlpha()
}

func windowLabel(in paneInfo) string {
	name := in.windowLabel
	if name == "" {
		name = in.windowName
	}
	return in.session + ":" + in.window + " " + name
}

// poll lists the panes and builds anew those that changed. A stack's header
// is left out, and a folded pane, waiting in the stacks session, goes under
// its stack's window.
func (s *server) poll() error {
	infos, err := s.tmux.panes()
	if err != nil {
		return err
	}
	byID := make(map[string]paneInfo, len(infos))
	for _, in := range infos {
		byID[in.id] = in
	}
	now := s.now()
	s.mu.RLock()
	old := s.panes
	s.mu.RUnlock()
	next := make(map[string]*pane, len(infos))
	order := make([]*pane, 0, len(infos))
	for _, in := range infos {
		if in.header {
			continue
		}
		at := in
		if in.session == "stacks" {
			h, ok := byID[in.head]
			if !ok {
				continue
			}
			at = h
		}
		label := windowLabel(at)
		p := old[in.id]
		switch {
		case p == nil || p.info.outputGen != in.outputGen || p.info.historyGen != in.historyGen:
			lines, err := s.tmux.capture(in.id, recentLines)
			if err != nil {
				continue // gone since the listing
			}
			changed := now
			if p != nil && slices.Equal(lines, p.lines) {
				changed = p.changed
			}
			p = newPane(in, label, s.branches.of(in.path, now), lines, changed)
		case p.label != label || p.info.title != in.title || p.info.path != in.path ||
			p.info.command != in.command || p.info.windowLabel != in.windowLabel ||
			p.info.sessionLabel != in.sessionLabel:
			p = newPane(in, label, s.branches.of(in.path, now), p.lines, p.changed)
		case !p.info.activity.Equal(in.activity):
			cp := *p
			cp.info.activity = in.activity
			p = &cp
		}
		next[in.id] = p
		order = append(order, p)
	}
	s.mu.Lock()
	s.panes, s.order, s.corpus = next, order, newCorpus(order)
	s.evict()
	s.mu.Unlock()
	select {
	case s.wake <- struct{}{}:
	default:
	}
	return nil
}

// evict drops the vectors no pane has any more, once they are many.
func (s *server) evict() {
	used := map[string]bool{}
	for _, p := range s.order {
		used[p.cardKey] = true
		for _, c := range p.chunks {
			used[c.key] = true
		}
	}
	if len(s.vectors) <= 2*len(used)+64 {
		return
	}
	kept := make(map[string][]float32, len(used))
	for k, v := range s.vectors {
		if used[k] {
			kept[k] = v
		}
	}
	s.vectors = kept
}

// pending gives the next texts to embed, with their keys.
func (s *server) pending(now time.Time, limit int) (keys, texts []string) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	panes := slices.Clone(s.order)
	sort.SliceStable(panes, func(i, j int) bool { return panes[i].info.activity.After(panes[j].info.activity) })
	seen := map[string]bool{}
	add := func(key, text string) bool {
		if _, ok := s.vectors[key]; ok || seen[key] {
			return len(keys) < limit
		}
		seen[key] = true
		keys, texts = append(keys, key), append(texts, text)
		return len(keys) < limit
	}
	for _, p := range panes {
		if !add(p.cardKey, p.card) {
			return keys, texts
		}
	}
	for _, p := range panes {
		quiet := now.Sub(p.changed) >= quietFor
		for i := len(p.chunks) - 1; i >= 0; i-- {
			c := p.chunks[i]
			if !c.closed && !quiet {
				continue
			}
			if !add(c.key, p.prefix+c.text) {
				return keys, texts
			}
		}
	}
	return keys, texts
}

// indexLoop embeds what is pending, a batch at a time, on a thread it keeps
// and sets apart (lowPriority).
func (s *server) indexLoop(ctx context.Context) {
	if s.emb == nil {
		return
	}
	runtime.LockOSThread() // never unlocked: the thread ends with the loop
	lowPriority()
	for {
		keys, texts := s.pending(s.now(), batchSize)
		if len(keys) == 0 {
			t := time.NewTimer(quietFor)
			select {
			case <-ctx.Done():
				t.Stop()
				return
			case <-s.wake:
			case <-t.C:
			}
			t.Stop()
			continue
		}
		vecs, err := s.emb.embed(texts)
		if err != nil {
			log.Printf("embed: %v", err)
			t := time.NewTimer(quietFor)
			select {
			case <-ctx.Done():
				t.Stop()
				return
			case <-t.C:
			}
			continue
		}
		s.mu.Lock()
		for i, k := range keys {
			s.vectors[k] = vecs[i]
		}
		s.mu.Unlock()
		if ctx.Err() != nil {
			return
		}
	}
}

func (s *server) queryVector(text string) []float32 {
	s.qmu.Lock()
	if v, ok := s.qcache[text]; ok {
		s.qmu.Unlock()
		return v
	}
	s.qmu.Unlock()
	v, err := s.emb.embedQuery(text)
	if err != nil {
		return nil
	}
	s.qmu.Lock()
	defer s.qmu.Unlock()
	s.qcache[text] = v
	s.qorder = append(s.qorder, text)
	if len(s.qorder) > qcacheSize {
		delete(s.qcache, s.qorder[0])
		s.qorder = s.qorder[1:]
	}
	return v
}

// search ranks the panes for a query, all but from, the pane the search runs
// from (none: all of them). It is left out before the ranking, so that the
// scores of the others are scaled without it.
func (s *server) search(raw, from string) []result {
	q := parseQuery(raw)
	var qvec []float32
	if s.emb != nil && q.semanticText() != "" {
		qvec = s.queryVector(q.semanticText())
	}
	now := s.now()
	weights := s.picks.weights(raw, now)
	s.mu.RLock()
	defer s.mu.RUnlock()
	panes := s.order
	if from != "" {
		panes = slices.DeleteFunc(slices.Clone(panes), func(p *pane) bool { return p.id == from })
	}
	r := ranking{corpus: s.corpus, panes: panes, vectors: s.vectors, qvec: qvec, alpha: s.alpha, picks: weights, now: now}
	return r.rank(q)
}

func (s *server) handle(conn net.Conn) {
	defer func() { _ = conn.Close() }()
	_ = conn.SetDeadline(time.Now().Add(10 * time.Second))
	req, err := bufio.NewReader(conn).ReadString('\n')
	if err != nil {
		return
	}
	f := strings.Split(strings.TrimSuffix(req, "\n"), "\t")
	arg := func(i int) string {
		if i < len(f) {
			return f[i]
		}
		return ""
	}
	w := bufio.NewWriter(conn)
	defer func() { _ = w.Flush() }()
	switch f[0] {
	case "query":
		s.writeResults(w, s.search(arg(1), arg(2)))
	case "locate":
		_, _ = fmt.Fprintln(w, s.locate(arg(1), arg(2)))
	case "pick":
		if err := s.pick(arg(1), arg(2), arg(3)); err != nil {
			_, _ = fmt.Fprintln(w, err)
			return
		}
		_, _ = fmt.Fprintln(w, "ok")
	case "preview":
		width, _ := strconv.Atoi(arg(3))
		s.writePreview(w, arg(1), arg(2), width)
	case "status":
		s.writeStatus(w)
	}
}

// ref names where a result lands: its chunk's key's first characters, which
// still find the chunk after the pane moved on (chunks keep their keys), and
// the line's place in the chunk, as <key>+<line>; or - for the pane.
func ref(r result) string {
	if r.chunk < 0 {
		return "-"
	}
	return r.pane.chunks[r.chunk].key[:12] + "+" + strconv.Itoa(r.line)
}

// writeResults writes a row per pane, best first: its id, the chunk to land
// on, and what fzf shows (the window, dimmed, then the title and the line
// that matched).
func (s *server) writeResults(w *bufio.Writer, results []result) {
	width := 0
	for _, r := range results {
		width = max(width, len([]rune(r.pane.label)))
	}
	for _, r := range results {
		title := r.pane.info.title
		if title == "" {
			title = r.pane.info.command
		}
		line := fmt.Sprintf("\033[38;2;83;94;115m%-*s\033[0m  %s", width, r.pane.label, oneLine(title))
		if r.snippet != "" {
			line += "  \033[38;2;83;94;115m·\033[0m  " + oneLine(r.snippet)
		}
		_, _ = fmt.Fprintf(w, "%s\t%s\t%s\n", r.pane.id, ref(r), line)
	}
}

func oneLine(s string) string { return strings.NewReplacer("\t", " ", "\n", " ").Replace(s) }

// chunkOf finds a ref's pane, chunk and line in the pane's lines (chunk -1:
// the pane itself, or a chunk it no longer has).
func (s *server) chunkOf(paneID, r string) (p *pane, chunk, line int) {
	s.mu.RLock()
	p = s.panes[paneID]
	s.mu.RUnlock()
	key, offset, _ := strings.Cut(r, "+")
	if p == nil || key == "-" || key == "" {
		return p, -1, -1
	}
	n, _ := strconv.Atoi(offset)
	for i, c := range p.chunks {
		if strings.HasPrefix(c.key, key) {
			return p, i, min(c.start+max(n, 0), c.end-1)
		}
	}
	return p, -1, -1
}

// locate gives the line to land on, counted from the top of the pane's
// history as tmux-tools search jump counts it, or nothing for the pane itself.
// The pane may have moved on since the search: its whole history is read
// again, wrapped lines joined as that count joins them, and the line looked
// for nearest where it was.
func (s *server) locate(paneID, r string) string {
	p, i, at := s.chunkOf(paneID, r)
	if p == nil || i < 0 {
		return ""
	}
	fromBottom := len(p.lines) - 1 - at
	all, err := s.tmux.capture(paneID, -1)
	if err != nil {
		return ""
	}
	want := len(all) - 1 - fromBottom
	for d := 0; d <= maxShift; d++ {
		for _, j := range []int{want - d, want + d} {
			if j >= 0 && j < len(all) && all[j] == p.lines[at] {
				return strconv.Itoa(j)
			}
		}
	}
	return strconv.Itoa(max(0, min(want, len(all)-1)))
}

// pick logs a pick, with the scores the panes have for the query now, the
// pane the search ran from left out as it was from the rows picked from, so
// that tune replays the ranking that was shown.
func (s *server) pick(paneID, raw, from string) error {
	if normalQuery(raw) == "" {
		return nil
	}
	results := s.search(raw, from)
	rec := pickRecord{Time: s.now().Unix(), Query: raw, Pane: paneID}
	for i, r := range results {
		if i == rankedFeatures {
			break
		}
		f := pickFeatures{Pane: r.pane.id, Lex: r.lex, Picks: r.picks, Recent: r.recent}
		if !math.IsInf(r.sem, -1) {
			sem := r.sem
			f.Sem = &sem
		}
		rec.Ranked = append(rec.Ranked, f)
	}
	return s.picks.add(rec)
}

// writePreview shows the pane's place, then the chunk with a few lines
// around it, the chunk on fzf's current-row colours; or the pane's last
// lines for the pane itself.
func (s *server) writePreview(w *bufio.Writer, paneID, r string, width int) {
	p, i, _ := s.chunkOf(paneID, r)
	if p == nil {
		return
	}
	dim := func(t string) { _, _ = fmt.Fprintf(w, "\033[38;2;83;94;115m%s\033[0m\n", t) }
	dim(p.label + "  ·  " + p.info.title)
	place := p.info.path
	if p.branch != "" {
		place += "  (" + p.branch + ")"
	}
	dim(place + "  ·  " + p.info.command)
	_, _ = fmt.Fprintln(w)
	from, to, litFrom, litTo := max(0, len(p.lines)-40), len(p.lines), -1, -1
	if i >= 0 {
		c := p.chunks[i]
		from, to, litFrom, litTo = max(0, c.start-contextRows), min(len(p.lines), c.end+contextRows), c.start, c.end
	}
	for j := from; j < to; j++ {
		line := p.lines[j]
		if j >= litFrom && j < litTo {
			for len([]rune(line)) < width {
				line += " "
			}
			_, _ = fmt.Fprintf(w, "\033[38;2;255;255;255;48;2;20;41;38m%s\033[0m\n", line)
			continue
		}
		_, _ = fmt.Fprintln(w, line)
	}
}

func (s *server) writeStatus(w *bufio.Writer) {
	// Everything without a vector yet, open chunks of busy panes included.
	keys, _ := s.pending(s.now().Add(24*time.Hour), math.MaxInt)
	s.mu.RLock()
	chunks := 0
	for _, p := range s.order {
		chunks += len(p.chunks)
	}
	panes, vectors, alpha := len(s.order), len(s.vectors), s.alpha
	s.mu.RUnlock()
	model := "loaded"
	if s.modelErr != nil {
		model = "none: " + s.modelErr.Error()
	}
	_, _ = fmt.Fprintf(w, "panes %d chunks %d vectors %d pending %d alpha %.2f model %s\n", panes, chunks, vectors, len(keys), alpha, model)
}

var errUsage = errors.New("usage")
