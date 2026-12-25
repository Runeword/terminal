# shellcheck shell=bash
# A template: Nix fills in each @…@ with a store path, as its
# passthru.tests entry in ../default.nix gives them, before the check runs
# this file.
#
# The formats the session keys run on (tools/sessions.conf, @session_*),
# checked without a client, as tmux checks its own formats (its
# regress/format-strings.sh): each test starts the tmux under test, the
# wrapper on the bundled tmux.conf, makes the sessions of a case by name, then
# has list-sessions -F expand the formats in each session. list-sessions
# leaves a % in what it expands as it is, where display -p would pass the
# result through strftime. Window and session ids come out as @w and $s. What
# needs a client, the drag's #{client_session}, and the keys pressed are
# windows.sh's and the smoke test's.

PATH=@tmux@/bin:$PATH

# Each test's tmux runs on a socket directory of its own: kill-server returns
# before the server has exited.
fresh() { TMUX_TMPDIR=$(mktemp -d) && export TMUX_TMPDIR; }

# serve NAME…: the tmux under test with a session of each NAME, made in that
# order, each a window running sleep: a shell would only slow the test down.
serve() {
  local args=(start-server \; set -g default-shell "$(command -v sh)") name
  fresh
  for name; do
    args+=(\; new-session -d -s "$name" 'sleep 600')
  done
  tmux "${args[@]}"
}

# rows FORMAT [NAME]: FORMAT expanded in each session, or in session NAME
# alone, a line each.
rows() {
  tmux list-sessions -f "#{||:#{==:$2,},#{==:#{session_name},$2}}" -F "$1" |
    sed -E 's/@[0-9]+/@w/g; s/\$[0-9]+/$s/g'
}

# Each session's next and previous session by number, round from the last to
# the first, which C-M-Enter and C-M-S-Enter carry a window to; how many
# sessions have a number, the last one's while they run 1..N; the number
# after the last, and whether that is free while they run 1..N, 1 or 0; and
# the number M-n gives a new session from that session: the one after its
# own, so that the new session comes between it and the next one. A session
# without a number, stacks among them, is left out of the order, and goes on
# to session 1 and back to the last one; M-n gives a new session from it the
# number after the last, while that is free and they run 1..N. A gap, which
# the session-closed hook closes as soon as it opens, leaves some sessions
# without a next or a previous one; as does a session 0, which plain tmux
# names its first session. Either leaves M-n, from a session without a
# number, no number to give, and so to tmux-boost sessions new (2 3 work).
order=$(
  row='#{session_name}|#{E:@session_next}|#{E:@session_prev}|#{E:@session_count}|#{E:@session_fresh}|#{E:@session_fresh_ok}|#{E:@session_after}'
  serve 1 2 3 stacks
  rows "$row"
  tmux kill-server
  serve 1 3
  rows "$row"
  tmux kill-server
  serve 1 2 3 4 5 6 7 8 9 10 11
  rows "$row" | grep -E '^(1|9|10|11)\|'
  tmux kill-server
  serve 1 2 work
  rows "$row"
  tmux kill-server
  serve 0 1
  rows "$row"
  tmux kill-server
  serve 2 3 work
  rows "$row"
  tmux kill-server
) || true
expected=$(
  cat <<'EOF'
1|2|3|3|4|1|2
2|3|1|3|4|1|3
3|1|2|3|4|1|4
stacks|1|3|3|4|1|4
1|||2|3|0|2
3|1||2|3|0|4
1|2|11|11|12|1|2
9|10|8|11|12|1|10
10|11|9|11|12|1|11
11|1|10|11|12|1|12
1|2|2|2|3|1|2
2|1|1|2|3|1|3
work|1|2|2|3|1|3
0|1||2|3|0|1
1|||2|3|0|2
2|3||2|3|0|3
3||2|2|3|0|4
work||2|2|3|0|
EOF
)
if [ "$order" = "$expected" ]; then
  ok "the session keys go by number: next and previous round from the last to the first, from 9 to 10, a session without a number left out, and a new session numbered after the current one, or after the last from a session without a number while the numbers run 1..N"
else
  fail "the session order in sessions 1 2 3 stacks, then 1 3, 1..11 (1, 9, 10, 11), 1 2 work, 0 1 and 2 3 work was
$order
expected
$expected"
fi

# The commands the keys run, from session 1 (one window), 2 (two, the first
# current, then the second) and 3: closing a session goes to the previous one
# first, round from the first to the last, and closes alone the only one
# (M-w, M-W); carrying a window goes to the end of the session, the window's
# own session renumbered, or, from a session's last window, marked for the
# session-closed hook (C-M-Enter, C-M-S-Enter); carrying it under its own
# number moves the windows there up (-b) when the number is taken, and
# renumbers the session it goes to, where a number past its last window would
# leave a gap (M-S-<n>); opening a session there moves the numbered sessions
# from that number on one number up first, each to a stand-in name, then to
# its new number, when a session has the number, and the client goes to it
# (M-n): to 2 among 1 2 3, to 4 after the last, then to 2 among 1 3, a gap,
# where nothing moves.
commands=$(
  serve 1 2 3
  tmux new-window -d -t =2: 'sleep 600'
  rows '#{E:@session_close}' 1
  rows '#{E:@session_close}' 2
  tmux set -g @session_to 3
  rows '#{E:@session_carry}' 2
  tmux set -g @session_to 2
  rows '#{E:@session_carry}' 1
  tmux set -g @session_to 1
  rows '#{E:@session_carry_at}' 2
  tmux select-window -t =2:2
  rows '#{E:@session_carry_at}' 2
  tmux set -g @session_to 2
  rows '#{E:@session_open}' 1
  tmux set -g @session_to 4
  rows '#{E:@session_open}' 3
  tmux kill-server
  serve 1 3
  tmux set -g @session_to 2
  rows '#{E:@session_open}' 1
  tmux kill-server
  serve 1
  rows '#{E:@session_close}' 1
  tmux kill-server
) || true
expected=$(
  cat <<'EOF'
switch-client -t '=3' ; kill-session -t '=1'
switch-client -t '=1' ; kill-session -t '=2'
switch-client -t '=3' ; move-window -s @w -t '=3:' ; move-window -r -t '$s'
set -g @session_moved '1' ; switch-client -t '=2' ; move-window -s @w -t '=2:'
switch-client -t '=1' ; move-window -s @w -b -t '=1:1' ; move-window -r -t '=1' ; move-window -r -t '$s'
switch-client -t '=1' ; move-window -s @w -t '=1:2' ; move-window -r -t '=1' ; move-window -r -t '$s'
rename-session -t '=2' '__tmux_shift_2' ; rename-session -t '=3' '__tmux_shift_3' ; rename-session -t '=__tmux_shift_2' '3' ; rename-session -t '=__tmux_shift_3' '4' ; new-session -d -s '2' ; switch-client -t '=2'
new-session -d -s '4' ; switch-client -t '=4'
new-session -d -s '2' ; switch-client -t '=2'
kill-session -t '=1'
EOF
)
if [ "$commands" = "$expected" ]; then
  ok "the session keys' commands close a session after going to the previous one, carry a window to the end of a session or under its own number, renumbering the session it leaves, and the one it goes to under its own number, or marking it for the session-closed hook when it was its last, and open a session, moving the sessions from its number on one number up when one has it"
else
  fail "the session keys' commands were
$commands
expected
$expected"
fi
