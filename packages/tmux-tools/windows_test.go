package main

import (
	"slices"
	"testing"
)

func TestShiftPlan(t *testing.T) {
	cases := []struct {
		name     string
		sessions []session
		current  string
		fresh    string
		renames  []session
	}{
		{
			name:     "the sessions after it move up, highest first",
			sessions: numberedSessions(1, 2, 3, 4),
			current:  "$2",
			fresh:    "3",
			renames:  []session{{id: "$4", name: "5"}, {id: "$3", name: "4"}},
		},
		{
			name:     "from the last",
			sessions: numberedSessions(1, 2, 3),
			current:  "$3",
			fresh:    "4",
		},
		{
			name:     "up to a gap only",
			sessions: numberedSessions(1, 2, 4),
			current:  "$1",
			fresh:    "2",
			renames:  []session{{id: "$2", name: "3"}},
		},
		{
			name:     "from a session without a number, after the last",
			sessions: append(numberedSessions(1, 2), session{id: "$7", name: "work"}),
			current:  "$7",
			fresh:    "3",
		},
	}
	for _, c := range cases {
		fresh, renames := shiftPlan(c.sessions, c.current)
		if fresh != c.fresh || !slices.Equal(renames, c.renames) {
			t.Errorf("%s: shiftPlan = %q, %v; want %q, %v", c.name, fresh, renames, c.fresh, c.renames)
		}
	}
}
