//go:build !linux

package main

import "syscall"

// lowPriority lowers the whole daemon's priority where a thread has none of
// its own: the indexer's work then yields to everything else, the daemon's
// searches included, which stay quick for being few and small.
func lowPriority() {
	_ = syscall.Setpriority(syscall.PRIO_PROCESS, 0, 19)
}
