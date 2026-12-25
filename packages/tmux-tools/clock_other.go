//go:build !linux && !darwin

package main

// monotonicMs can't read tmux's clock here: no sweep starts on a switch.
func monotonicMs() int64 {
	return -1
}
