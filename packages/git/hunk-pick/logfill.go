package main

// log-fill fills the log cache (logcache.go) with the whole history of HEAD,
// in the background: log-rows starts it, detached from the picker and at the
// lowest priority, when HEAD isn't one of the cache's tips, and it leaves at
// once while another log-fill holds the cache's fill lock.
//
// It first reads the facts of the commits the cache lacks (git log: 12 s for
// the whole of nixpkgs, once), so that the whole history soon lists from the
// cache, then diffs each commit whose change the cache lacks, the newest
// first (3 minutes of one core for nixpkgs, once; about a second for a week
// of its commits after that), keeping what it has every minute, so that a
// fill cut short loses little and the next one carries on. It keeps to one
// core: more processes finish sooner but cost more in all (16 of them diffed
// nixpkgs 3.9 times as fast for 2.4 times the CPU), on a laptop.

import (
	"os"
	"os/exec"
	"strings"
	"syscall"
	"time"
)

// fillBatch is how many commits one git log diffs: about a second's worth.
const fillBatch = 5000

// startFill starts log-fill in its own session, so that it outlives the
// picker (fzf kills the process group of the commands it runs as it exits),
// unless GIT_HUNK_PICK_LOG_FILL is 0.
func startFill() {
	if os.Getenv("GIT_HUNK_PICK_LOG_FILL") == "0" {
		return
	}
	exe, err := os.Executable()
	if err != nil {
		return
	}
	cmd := exec.Command(exe, "log-fill")
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	if cmd.Start() == nil {
		_ = cmd.Process.Release()
	}
}

// runLogFill is log-fill.
func runLogFill() error {
	_ = syscall.Setpriority(syscall.PRIO_PROCESS, 0, 19)
	c := openLogCache()
	if c == nil {
		return nil
	}
	unlock, ok := c.lockFill()
	if !ok {
		return nil
	}
	defer unlock()
	return c.fill(time.Minute)
}

// fill fills the cache with the whole history of HEAD, keeping what it has
// learnt each time every has passed.
func (c *logCache) fill(every time.Duration) error {
	out, err := exec.Command("git", "rev-parse", "--verify", "--quiet", "HEAD").Output()
	head := strings.TrimSpace(string(out))
	if err != nil || head == "" || c.filled(head) {
		return nil
	}
	// The commits HEAD has and no tip has: the cache holds the others.
	tips := c.tips()
	args := []string{"--ignore-missing", "--format=" + factsFormat, "HEAD"}
	if len(tips) > 0 {
		args = append(append(args, "--not"), tips...)
	}
	var lack []commitFacts
	var todo []string
	n := 0
	err = logCommits(nil, false, func(f commitFacts) error {
		n++
		got, ok := c.lookup(f.hash)
		if !ok {
			lack = append(lack, f)
		}
		if !ok || got.change == changeUnknown {
			todo = append(todo, f.hash)
		}
		return nil
	}, args...)
	if err != nil {
		return err
	}
	if len(tips) == 0 {
		c.setCount(head, n)
	}
	// Facts without changes are kept first only where they are many, for
	// --all to list from the cache meanwhile; else the changes come soon.
	if len(lack) > journalMax {
		if err := c.keep(lack); err != nil {
			return err
		}
	}
	var learnt []commitFacts
	last := time.Now()
	for i := 0; i < len(todo); i += fillBatch {
		got, err := changesOf(todo[i:min(i+fillBatch, len(todo))])
		if err != nil {
			return err
		}
		for _, f := range got {
			learnt = append(learnt, f)
		}
		if time.Since(last) >= every {
			if err := c.keep(learnt); err != nil {
				return err
			}
			learnt, last = nil, time.Now()
		}
	}
	if err := c.keep(learnt); err != nil {
		return err
	}
	c.addTip(head)
	return nil
}
