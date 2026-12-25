//go:build darwin

package main

import (
	"encoding/binary"
	"syscall"
	"time"
)

// monotonicMs reads CLOCK_MONOTONIC in milliseconds as macOS's libc makes it
// for tmux's get_timer (tmux.c): the time of day less the time the system
// booted (kern.boottime, a struct timeval, which syscall.Sysctl gives as a
// string short of its last padding byte), or -1 if it can't.
func monotonicMs() int64 {
	value, err := syscall.Sysctl("kern.boottime")
	raw := []byte(value)
	if err != nil || len(raw) < 12 {
		return -1
	}
	sec := int64(binary.LittleEndian.Uint64(raw[0:8]))
	usec := int64(int32(binary.LittleEndian.Uint32(raw[8:12])))
	now := time.Now()
	return ((now.Unix()-sec)*1_000_000 + int64(now.Nanosecond()/1000) - usec) / 1000
}
