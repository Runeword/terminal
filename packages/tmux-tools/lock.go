package main

import (
	"errors"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// lockTimeout is how long a step waits for the lock before it goes on without
// it: a step that hung holding it would otherwise hold every other step's keys.
const lockTimeout = 5 * time.Second

// lockPoll is how often a step tries the lock while another holds it: a
// blocking flock couldn't be given up at lockTimeout.
const lockPoll = 2 * time.Millisecond

// lockPath is the lock's file, next to the tmux server's socket: the one $TMUX
// names, or without it the default server's, in a directory no other user can
// write to.
func lockPath(tmuxEnv, tmpdir string, uid int) string {
	socket, _, _ := strings.Cut(tmuxEnv, ",")
	if socket == "" {
		if tmpdir == "" {
			tmpdir = "/tmp"
		}
		socket = filepath.Join(tmpdir, "tmux-"+strconv.Itoa(uid), "default")
	}
	return socket + ".stack.lock"
}

// lock takes an exclusive flock(2) on path, trying until timeout, and returns
// the file it holds it through and whether it got it. The lock lasts as long
// as the file is open, and so until the process exits, however it exits: no
// step can leave it behind. The file is opened close-on-exec, as Go opens
// every file, so no program a step starts, a tmux server among them, keeps it.
// The lock was a directory, made with mkdir and holding its holder's pid,
// which a step that found that pid gone removed to take the lock itself: two
// steps that both found it so could both remove it, the second the lock the
// first had just taken, and both go on.
func lock(path string, timeout time.Duration) (*os.File, bool) {
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_APPEND, 0o600)
	if err != nil {
		return nil, false
	}
	deadline := time.Now().Add(timeout)
	for {
		err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB)
		if err == nil {
			return f, true
		}
		if !errors.Is(err, syscall.EWOULDBLOCK) && !errors.Is(err, syscall.EINTR) {
			return f, false
		}
		if !time.Now().Before(deadline) {
			return f, false
		}
		time.Sleep(lockPoll)
	}
}
