# shellcheck shell=bash
# A template: Nix fills in each @…@ with a store path, as its
# passthru.tests entry in ../default.nix gives them, before the check runs
# this file.
#
# The formats the session keys run on (tmux.conf, @session_* under Alt+Tab),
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
# sessions have a number, the last one's while they run 1..N; a new
# session's number, the one after it, and whether that is free while they
# run 1..N (M-n), 1 or 0. A session without a number, stacks among them, is
# left out of the order, and goes on to session 1 and back to the last one. A
# gap, which the session-closed hook closes as soon as it opens, leaves some
# sessions without a next or a previous one, and M-n to __tmux_new_session;
# as does a session 0, which plain tmux names its first session.
order=$(
  row='#{session_name}|#{E:@session_next}|#{E:@session_prev}|#{E:@session_count}|#{E:@session_fresh}|#{E:@session_fresh_ok}'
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
) || true
expected=$(
  cat <<'EOF'
1|2|3|3|4|1
2|3|1|3|4|1
3|1|2|3|4|1
stacks|1|3|3|4|1
1|||2|3|0
3|1||2|3|0
1|2|11|11|12|1
9|10|8|11|12|1
10|11|9|11|12|1
11|1|10|11|12|1
1|2|2|2|3|1
2|1|1|2|3|1
work|1|2|2|3|1
0|1||2|3|0
1|||2|3|0
EOF
)
if [ "$order" = "$expected" ]; then
  ok "the session keys go by number: next and previous round from the last to the first, from 9 to 10, a session without a number left out, and a new session numbered after the last while the numbers run 1..N"
else
  fail "the session order in sessions 1 2 3 stacks, then 1 3, 1..11 (1, 9, 10, 11), 1 2 work and 0 1 was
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
# number moves the windows there up (-b) when the number is taken (M-S-<n>).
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
switch-client -t '=1' ; move-window -s @w -b -t '=1:1' ; move-window -r -t '$s'
switch-client -t '=1' ; move-window -s @w -t '=1:2' ; move-window -r -t '$s'
kill-session -t '=1'
EOF
)
if [ "$commands" = "$expected" ]; then
  ok "the session keys' commands close a session after going to the previous one, carry a window to the end of a session or under its own number, renumbering the session it leaves, or marking it for the session-closed hook when it was its last"
else
  fail "the session keys' commands were
$commands
expected
$expected"
fi
