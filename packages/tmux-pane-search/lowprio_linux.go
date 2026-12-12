//go:build linux

package main

import (
	"os"
	"strconv"
	"strings"

	"golang.org/x/sys/unix"
)

// lowPriority gives the calling thread the lowest priority (a nice of 19 is
// a thread's own on Linux) and, on a CPU with efficiency cores, those cores.
func lowPriority() {
	_ = unix.Setpriority(unix.PRIO_PROCESS, unix.Gettid(), 19)
	data, err := os.ReadFile("/sys/devices/cpu_atom/cpus")
	if err != nil {
		return
	}
	var set unix.CPUSet
	for _, part := range strings.Split(strings.TrimSpace(string(data)), ",") {
		lo, hi, isRange := strings.Cut(part, "-")
		a, err1 := strconv.Atoi(lo)
		b := a
		var err2 error
		if isRange {
			b, err2 = strconv.Atoi(hi)
		}
		if err1 != nil || err2 != nil {
			return
		}
		for c := a; c <= b; c++ {
			set.Set(c)
		}
	}
	if set.Count() > 0 {
		_ = unix.SchedSetaffinity(0, &set)
	}
}
