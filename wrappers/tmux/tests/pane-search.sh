# shellcheck shell=bash
# A template: Nix fills in each @…@ with a store path, as its
# passthru.tests entry in ../default.nix gives them, before the check runs
# this file.
#
# The pane search (Alt+?: scripts/pane-search.sh, packages/tmux-pane-search),
# end to end, with its model: the tmux under test on the bundled tmux.conf,
# three panes printing what a Claude session, a shell and some notes would,
# and the search's daemon, started by the first query, from outside tmux and
# with no locale, as the build runs it. First the queries as the popup asks
# them, then Alt+?, the words and Enter typed into a client attached in a
# config-less tmux, which plays the terminal. Each block runs in $(…), which
# a failing command ends without ending the check.

PATH=@tmux@/bin:@tmuxPaneSearch@/bin:@tmuxBoost@/bin:@fzf@/bin:$PATH
export XDG_STATE_HOME=$HOME/state
TMUX_TMPDIR=$(mktemp -d) && export TMUX_TMPDIR
outer() { @plainTmux@/bin/tmux -L term "$@"; }

# Where a query lands: the first pane's session and window, and the line,
# counted from the top of its history, or none for the pane itself.
lands() {
  local row pane
  row=$(tmux-pane-search query -- "$1" | head -1)
  pane=${row%%$'\t'*}
  printf '%s=%s[%s]' "$1" "$(tmux display -p -t "$pane" '#S:#W')" "$(tmux-pane-search locate "$pane" "$(printf '%s' "$row" | cut -f2)")"
}

# The words of a title, the last one as it is being typed, land on the line
# of the session that has most of them; a word half typed finds the title,
# and so the pane itself; words on no pane find the notes by what they mean;
# and the line that matched is the one landed on. The first query starts the
# daemon; a pane's last chunk waits for the pane to be quiet for 3 s before
# it is embedded.
landed=$(
  work=$HOME/work
  mkdir -p "$work/openshell-nix" "$work/ml-notes"
  tmux start-server \; set -g default-shell "$(command -v sh)" \; \
    new-session -d -s 1 -n work -x 120 -y 30 -c "$work/openshell-nix" \
    "printf '%s\n' '> add a launch menu to the sandbox picker' '⏺ I will read launcher.go first.' '  Reading launcher.go (240 lines)' '⏺ The menu lists sessions and their sandboxes.'; sleep 600" \; \
    select-pane -t =1:work -T 'Openshell launch menu' \; \
    new-window -d -t =1: -n logs -c "$work" "printf '%s\n' '\$ nix flake check' 'building checks...' 'all checks passed'; sleep 600" \; \
    new-session -d -s 2 -n notes -x 120 -y 30 -c "$work/ml-notes" \
    "printf '%s\n' 'Notes on backpropagation:' 'gradients flow backwards through each layer' 'the network weights are updated by gradient descent during training'; sleep 600"
  for _ in $(seq 150); do
    case $(tmux-pane-search status 2>&1) in *"panes 3 "*"pending 0 "*"model loaded"*) break ;; esac
    sleep 0.1
  done
  for q in 'openshell launch menu' 'opensh' 'how do models learn ' 'flake check ' 'reading launcher '; do
    lands "$q"
    printf '|'
  done
  printf '%s' "$(tmux-pane-search status 2>&1)"
) || true
expected='openshell launch menu=1:work[0]|opensh=1:work[]|how do models learn =2:notes[0]|flake check =1:logs[0]|reading launcher =1:work[2]|'
case $landed in
  "$expected"*) ok "the pane search ranks panes by the words of their titles and output, a word half typed and words they only mean included, and lands on the line that matched" ;;
  *) fail "the pane search landed '$landed', expected '$expected' then its status" ;;
esac

# A search leaves out the pane it runs from ($TMUX_PANE_SEARCH_FROM, which
# the popup sets to the pane it opens over): 'flake check ', which lands on
# the logs from outside tmux (above), lists the two other panes from the
# logs, none of the logs' rows.
left=$(
  logs=$(tmux display -p -t =1:logs '#{pane_id}')
  TMUX_PANE_SEARCH_FROM=$logs tmux-pane-search query -- 'flake check ' |
    awk -F '\t' -v logs="$logs" '$1 == logs { mine++ } END { printf "%d rows, %d of the logs", NR, mine }'
) || true
if [ "$left" = "2 rows, 0 of the logs" ]; then
  ok "the pane search leaves out the pane it runs from"
else
  fail "the pane search from the logs listed '$left', expected '2 rows, 0 of the logs'"
fi

# Alt+? (ESC ?, as Alacritty sends it) opens the popup on a client on 1:logs,
# which the popup leaves out: it lists 1:1 work and not 1:2 logs. The words
# typed rank the notes first, by meaning, and Enter lands there in copy
# mode, on the notes' first line, and logs the pick.
popped=$(
  tmux set-hook -g client-attached 'wait-for -S attached'
  outer -f /dev/null new-session -d -x 120 -y 30 "env -u TMUX tmux -u -T RGB attach -t =1:logs"
  timeout 10 tmux wait-for attached
  client=$(tmux list-clients -F '#{client_name}')
  outer send-keys -H 1b 3f
  for _ in $(seq 50); do
    outer capture-pane -p | grep -q '1:1 work' && break
    sleep 0.1
  done
  printf 'logs listed %s|' "$(outer capture-pane -p | grep -c '1:2 logs')"
  outer send-keys -l 'how do models learn '
  for _ in $(seq 50); do
    outer capture-pane -p | awk '/how do models learn/ { getline; found = /notes/ } END { exit !found }' && break
    sleep 0.1
  done
  outer send-keys Enter
  for _ in $(seq 50); do
    [ "$(tmux display -p -c "$client" '#{pane_in_mode}')" = 1 ] && break
    sleep 0.1
  done
  printf '%s|%s' "$(tmux display -p -c "$client" '#S:#W #{pane_in_mode} [#{copy_cursor_line}]')" \
    "$(grep -c '"q":"how do models learn' "$XDG_STATE_HOME/tmux-pane-search/picks.jsonl" 2>/dev/null)"
) || true
if [ "$popped" = "logs listed 0|2:notes 1 [Notes on backpropagation:]|1" ]; then
  ok "Alt+? opens the pane search without the pane it opens over, and the words typed then Enter land on the line of the pane they mean, in copy mode, the pick logged"
else
  fail "Alt+?, 'how do models learn ' and Enter left '$popped' (the rows of 1:2 logs listed, the client's place, then the picks logged), expected 'logs listed 0|2:notes 1 [Notes on backpropagation:]|1'"
fi

# The daemon ends with its tmux server, taking its socket with it.
ended=$(
  sock=$(tmux display -p '#{socket_path}').pane-search
  outer kill-server 2>/dev/null
  tmux kill-server 2>/dev/null
  for _ in $(seq 100); do
    [ -e "$sock" ] || break
    sleep 0.1
  done
  [ -e "$sock" ] && echo "$sock stays" || echo gone
) || true
if [ "$ended" = gone ]; then
  ok "the pane search's daemon ends with its tmux server"
else
  fail "the pane search's daemon outlived its tmux server: $ended"
fi
