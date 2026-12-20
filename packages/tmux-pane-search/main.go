// Command tmux-pane-search finds a tmux pane from a few words typed: its
// title, its folder, its window's and session's AI names, or what it printed
// lately, by the words and by what they mean, so that "openshell launch menu"
// finds the Claude session working on that menu. tools/search.conf runs it,
// on Alt+? in tmux.conf, in a popup (scripts/pane-search.sh), which reruns
// the query on every keystroke, shows the panes best first, and lands on the
// line that matched, in copy mode, as Alt+/ does (scripts/search-panes.sh
// jump).
//
// A daemon per tmux server keeps everything in memory (serve.go); the first
// query starts it. The model, mdbr-leaf-ir, runs in it through ONNX Runtime
// (embed.go). Only the pick log is written to disk (picks.go).
//
//	tmux-pane-search query WORDS...        rows: pane, chunk, what fzf shows
//	tmux-pane-search locate PANE CHUNK     the line to land on, from the top
//	tmux-pane-search pick PANE WORDS...    log that a search went to PANE
//	tmux-pane-search preview PANE CHUNK    the chunk among its lines
//	tmux-pane-search status                what the daemon holds
//	tmux-pane-search serve                 run the daemon (query starts it)
//	tmux-pane-search tune [-apply]         replay the logged picks at each
//	                                       weight between keyword and meaning
//
// -S SOCKET, before the subcommand's arguments, names the tmux server's
// socket; $TMUX names it otherwise.
//
// $TMUX_PANE_SEARCH_FROM names the pane a search runs from, which query and
// pick leave out (pane-search.sh sets it to the pane the popup opens over):
// there is nowhere to go in it, and it is the pane most likely to hold the
// words typed, in a question to its Claude about the pane looked for.
// Searched from the pane where a question about a Fable review was being
// typed, "review fable" ranked that pane first: short, so that each of its
// words counted more than in the review. A variable rather than a flag, so
// that the script, read live from the tree, still runs a binary from before
// it, which ignores the variable where it would refuse the flag.
package main

import (
	"bufio"
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"strings"
	"syscall"
	"time"
)

// modelDir and ortLibrary are set at build time (default.nix ldflags) to the
// pinned model's directory and ONNX Runtime's shared library.
var (
	modelDir   = ""
	ortLibrary = ""
)

func main() {
	if err := run(os.Args[1:], os.Stdout); err != nil {
		if errors.Is(err, errUsage) {
			fmt.Fprintln(os.Stderr, "usage: tmux-pane-search query|locate|pick|preview|status|serve|tune [-S socket] ...")
			os.Exit(2)
		}
		fmt.Fprintln(os.Stderr, "tmux-pane-search:", err)
		os.Exit(1)
	}
}

func run(args []string, out io.Writer) error {
	if len(args) == 0 {
		return errUsage
	}
	fs := flag.NewFlagSet(args[0], flag.ContinueOnError)
	socket := fs.String("S", "", "the tmux server's socket")
	apply := fs.Bool("apply", false, "tune: keep the best weight")
	if err := fs.Parse(args[1:]); err != nil {
		return errUsage
	}
	tc := tmuxClient{socket: *socket}
	rest := fs.Args()
	clean := func(s []string) string { return oneLine(strings.Join(s, " ")) }
	from := oneLine(os.Getenv("TMUX_PANE_SEARCH_FROM"))
	switch args[0] {
	case "serve":
		return serveMain(tc)
	case "query":
		return request(tc, "query\t"+clean(rest)+"\t"+from, out)
	case "status":
		return request(tc, "status", out)
	case "locate", "preview":
		if len(rest) != 2 {
			return errUsage
		}
		line := args[0] + "\t" + rest[0] + "\t" + rest[1]
		if args[0] == "preview" {
			line += "\t" + os.Getenv("FZF_PREVIEW_COLUMNS")
		}
		return request(tc, line, out)
	case "pick":
		if len(rest) < 1 {
			return errUsage
		}
		return request(tc, "pick\t"+rest[0]+"\t"+clean(rest[1:])+"\t"+from, out)
	case "tune":
		return tuneMain(out, *apply)
	}
	return errUsage
}

// request sends one request to the daemon and copies its answer out,
// starting the daemon first if none answers.
func request(tc tmuxClient, line string, out io.Writer) error {
	sock, err := daemonSocket(tc)
	if err != nil {
		return err
	}
	conn, err := net.DialTimeout("unix", sock, time.Second)
	if err != nil {
		if conn, err = startDaemon(tc, sock); err != nil {
			return err
		}
	}
	defer func() { _ = conn.Close() }()
	if _, err := fmt.Fprintf(conn, "%s\n", line); err != nil {
		return err
	}
	_, err = io.Copy(out, bufio.NewReader(conn))
	return err
}

// startDaemon starts a daemon in a session of its own, so that it outlives
// the popup, and waits for it to answer: its first answer comes once it has
// listed and read every pane, before any vector is made.
func startDaemon(tc tmuxClient, sock string) (net.Conn, error) {
	exe, err := os.Executable()
	if err != nil {
		return nil, err
	}
	args := []string{"serve"}
	if tc.socket != "" {
		args = append(args, "-S", tc.socket)
	}
	cmd := exec.Command(exe, args...)
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	if err := cmd.Start(); err != nil {
		return nil, err
	}
	_ = cmd.Process.Release()
	t := time.NewTicker(20 * time.Millisecond)
	defer t.Stop()
	deadline := time.Now().Add(5 * time.Second)
	for range t.C {
		conn, err := net.DialTimeout("unix", sock, time.Second)
		if err == nil {
			return conn, nil
		}
		if time.Now().After(deadline) {
			return nil, fmt.Errorf("no daemon answered at %s: %w", sock, err)
		}
	}
	return nil, errors.New("unreachable")
}

func tuneMain(out io.Writer, apply bool) error {
	f, err := os.Open(stateDir() + "/picks.jsonl")
	if err != nil {
		return err
	}
	defer func() { _ = f.Close() }() // read only: nothing to lose
	records, err := readPicks(f)
	if err != nil {
		return err
	}
	if len(records) == 0 {
		return errors.New("no picks logged yet")
	}
	results := tune(records)
	_, _ = fmt.Fprintf(out, "%d picks\nalpha  first   mrr\n", len(records))
	for _, r := range results {
		_, _ = fmt.Fprintf(out, "%.2f   %5.1f%%  %.3f\n", r.alpha, 100*r.top1, r.mrr)
	}
	if !apply {
		return nil
	}
	if err := saveAlpha(results[0].alpha); err != nil {
		return err
	}
	_, _ = fmt.Fprintf(out, "kept %.2f\n", results[0].alpha)
	return nil
}
