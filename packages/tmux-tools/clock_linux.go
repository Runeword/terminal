//go:build linux

package main

import (
	"syscall"
	"unsafe"
)

// clockMonotonic is CLOCK_MONOTONIC, linux/time.h's.
const clockMonotonic = 1

// monotonicMs reads CLOCK_MONOTONIC in milliseconds, as tmux's get_timer
// does (tmux.c), or -1 if it can't.
func monotonicMs() int64 {
	var ts syscall.Timespec
	_, _, errno := syscall.Syscall(syscall.SYS_CLOCK_GETTIME, clockMonotonic, uintptr(unsafe.Pointer(&ts)), 0)
	if errno != 0 {
		return -1
	}
	return int64(ts.Sec)*1000 + int64(ts.Nsec)/1_000_000
}
