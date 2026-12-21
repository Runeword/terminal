package main

import (
	"context"
	"os/exec"
	"time"
)

// callTimeout bounds a tmux call: run-shell holds the keys typed after a step's
// key back until the step ends, so a call that hung would hold them for good.
// The header's wait for its event has none.
const callTimeout = 5 * time.Second

// runner runs one tmux call and returns what it printed.
type runner interface {
	run(args []string) (string, error)
}

// execTmux runs the tmux the PATH names, as stack.sh did, so that a tmux put
// first on the server's PATH (the smoke test's counting one) sees every call.
type execTmux struct{}

func (execTmux) run(args []string) (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), callTimeout)
	defer cancel()
	out, err := exec.CommandContext(ctx, "tmux", args...).Output()
	return string(out), err
}

// batch is a tmux command list for one call: tmux runs a call's commands in
// one go, with no hook between them, and stops at the first that fails.
type batch []string

func (b *batch) add(cmd ...string) {
	if len(*b) > 0 {
		*b = append(*b, ";")
	}
	*b = append(*b, cmd...)
}
