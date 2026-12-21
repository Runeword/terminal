package main

import (
	"slices"
	"strconv"
	"testing"
)

// numberedSessions are sessions named by the numbers given, each with the id
// $<number>.
func numberedSessions(numbers ...int) []session {
	var s []session
	for _, n := range numbers {
		s = append(s, session{id: "$" + strconv.Itoa(n), name: strconv.Itoa(n)})
	}
	return s
}

func TestRenumberPlan(t *testing.T) {
	pts := client{name: "/dev/pts/2", on: "$10"}
	cases := []struct {
		name     string
		sessions []session
		clients  []client
		moved    string
		closed   string
		want     []string
	}{
		{
			name:     "a middle session closed",
			sessions: numberedSessions(1, 3),
			clients:  []client{{name: "/dev/pts/1", on: "$1", hasLast: true}},
			closed:   "2",
			want:     []string{"rename-session -t =3 2", "refresh-client -S -t /dev/pts/1"},
		},
		{
			name:     "a session 0 goes up",
			sessions: numberedSessions(0, 1, 3),
			want:     []string{"rename-session -t =1 2", "rename-session -t =0 1"},
		},
		{
			name:     "names stay",
			sessions: append(numberedSessions(2), session{id: "$9", name: "work"}),
			want:     []string{"rename-session -t =2 1"},
		},
		{
			// tmux sent the client to 10, before 2 as text: it goes on to 1.
			name:     "the client tmux moved",
			sessions: numberedSessions(1, 3, 4, 5, 6, 7, 8, 9, 10),
			clients:  []client{pts},
			closed:   "2",
			want: []string{
				"switch-client -c '/dev/pts/2' -t '$1'",
				"rename-session -t =3 2", "rename-session -t =4 3", "rename-session -t =5 4",
				"rename-session -t =6 5", "rename-session -t =7 6", "rename-session -t =8 7",
				"rename-session -t =9 8", "rename-session -t =10 9",
				"refresh-client -S -t /dev/pts/2",
			},
		},
		{
			name:     "a client that came with its window",
			sessions: numberedSessions(1, 3, 4, 5, 6, 7, 8, 9, 10),
			clients:  []client{pts},
			moved:    "2",
			closed:   "2",
			want: []string{
				"rename-session -t =3 2", "rename-session -t =4 3", "rename-session -t =5 4",
				"rename-session -t =6 5", "rename-session -t =7 6", "rename-session -t =8 7",
				"rename-session -t =9 8", "rename-session -t =10 9",
				"set -gu @session_moved", "refresh-client -S -t /dev/pts/2",
			},
		},
		{
			name:     "two clients there, neither told from the other",
			sessions: numberedSessions(1, 3, 4, 5, 6, 7, 8, 9, 10),
			clients:  []client{pts, {name: "/dev/pts/3", on: "$10"}},
			closed:   "2",
			want: []string{
				"rename-session -t =3 2", "rename-session -t =4 3", "rename-session -t =5 4",
				"rename-session -t =6 5", "rename-session -t =7 6", "rename-session -t =8 7",
				"rename-session -t =9 8", "rename-session -t =10 9",
				"refresh-client -S -t /dev/pts/2", "refresh-client -S -t /dev/pts/3",
			},
		},
		{
			// From the first, tmux and the bar both go to the last.
			name:     "the first closed",
			sessions: numberedSessions(2, 3),
			clients:  []client{{name: "/dev/pts/4", on: "$3"}},
			closed:   "1",
			want:     []string{"rename-session -t =2 1", "rename-session -t =3 2", "refresh-client -S -t /dev/pts/4"},
		},
	}
	for _, c := range cases {
		if got := renumberPlan(c.sessions, c.clients, c.moved, c.closed); !slices.Equal(got, c.want) {
			t.Errorf("%s:\n got  %q\n want %q", c.name, got, c.want)
		}
	}
}

func TestPosition(t *testing.T) {
	cases := []struct{ lines, want, at string }{
		{"$1\n$2\n$3\n", "$2", "2"},
		{"$1\n$2\n", "$1", "1"},
		{"$1\n$2\n", "$9", ""},
		{"", "$1", ""},
	}
	for _, c := range cases {
		if got := position(c.lines, c.want); got != c.at {
			t.Errorf("position(%q, %q) = %q, want %q", c.lines, c.want, got, c.at)
		}
	}
}
