#!/bin/sh
# Stacked panes (tmux.conf, Stacked panes): a stack is a column's panes, one
# open in the window and the others folded away. tmux keeps every pane of a
# window on screen, at least a line high, so a folded pane leaves the window:
# it waits in a window of the stacks session, which the bar and the session
# keys leave out, and swap-pane brings it back in the open pane's place. A
# header pane above the open one lists the stack's titles, one per line, as
# many lines as the stack has panes: the open pane's last, right above it, and
# the folded ones back round the stack from it, the previous pane at the top,
# the next right above the open pane's title, each led by its number, its
# place in the stack (stack-header.sh). It holds the stack in its pane
# options:
#   @stack_members  the stack's panes in their order, the open one among them
#   @stack_open     the one open in the window, right under the header
#   @stack_working  1 while a folded pane is a working Claude, which the window
#                   list marks (@claude_working)
# Each member names its header in @stack_head. Each step signals the stacks
# channel, on which the headers wait to redraw (wait-for). The steps:
#   toggle <pane> <client>    stack the pane's column, or unstack its stack
#   add <pane>                open a new pane into the pane's stack (M-V)
#   open <pane>               open a folded pane of a stack
#   click <header> <line>     open the folded pane on that line of the header
#   cycle <pane> <1|-1>       go to the next or the previous pane of the
#                             window, a stack's folded ones in its place
#                             (Ctrl+Tab, Ctrl+Shift+Tab)
#   close <pane> <next|prev>  close a stack's open pane, and open the next one
#                             or the previous one (M-w, M-W)
#   sync <header>             bring a stack in line with its panes: forget the
#                             closed ones, open another when the open one
#                             closed, unstack a stack left with one, and keep
#                             the header as high as the stack has panes (the
#                             header runs it before each draw)
#   release <header> <open>   give a header's folded panes back to the window,
#                             under <open>, or close them with the window (the
#                             header runs it as it goes away)
#
# The lists of pane ids (%3 %5 …) are split into words on purpose: an id holds
# no space, and set -f keeps a word from globbing.
# shellcheck disable=SC2086,SC2046
set -f
dir=${0%/*}
step=$1
shift

# One step at a time: a key's step and a header's sync can come at once, and
# each reads a stack and then changes it. The lock is a directory next to the
# server's socket, made with mkdir, which holds the pid of the step holding
# it; a holder gone without letting go, hung up with its header, leaves it to
# the next. After 5 s a step goes on without it.
lock() {
  lockdir=${TMUX%%,*}.stack-lock
  [ "${TMUX%%,*}" ] || lockdir=${TMUX_TMPDIR:-/tmp}/tmux-stack-lock-$(id -u)
  tries=0
  until mkdir "$lockdir" 2>/dev/null; do
    holder=$(cat "$lockdir/pid" 2>/dev/null)
    if [ "$holder" ] && ! kill -0 "$holder" 2>/dev/null; then
      rm -rf "$lockdir"
      continue
    fi
    tries=$((tries + 1))
    [ "$tries" -gt 50 ] && return 0
    sleep 0.1
  done
  echo $$ >"$lockdir/pid"
  trap 'rm -rf "$lockdir"' EXIT
}

# A pane option, empty when unset or when the pane is gone.
opt() { tmux show -pqv -t "$1" "$2" 2>/dev/null; }

# A pane in a session: one whose window is going still answers, with none.
alive() { [ "$(tmux display -p -t "$1" '#{session_name}' 2>/dev/null)" ]; }

folded() { [ "$(tmux display -p -t "$1" '#{session_name}' 2>/dev/null)" = stacks ]; }

# Bring a folded pane back under the header, in the room the open pane left,
# which the header took when the open pane closed; or, when the pane beside it
# in a row took that room, in room the header takes first.
unfold() {
  tmux join-pane -d -v -s "$1" -t "$2" 2>/dev/null ||
    tmux resize-pane -t "$2" -y 8 \; join-pane -d -v -s "$1" -t "$2"
}

# Fold a pane away into a window of the stacks session, made around the first
# pane folded into it: a session can't start without a window, so it starts on
# a stand-in, closed right after. The session closes on its own once its last
# pane leaves.
park() {
  if tmux has-session -t =stacks 2>/dev/null; then
    tmux break-pane -d -s "$1" -t =stacks:
  else
    tmux new-session -d -s stacks -n hold 'sleep 60' \; break-pane -d -s "$1" -t =stacks: \; kill-window -t =stacks:hold
  fi
}

# Unset pane-border-indicators in <window> unless a header other than <header>
# is left in it, and pane-border-status, which stacks set before their titles
# moved into the header.
borders() {
  tmux list-panes -t "$1" -F '#{pane_id} #{@stack_members}' | awk -v h="$2" '$1 != h && NF > 1 { found = 1 } END { exit !found }' ||
    tmux set -wu -t "$1" pane-border-indicators \; set -wu -t "$1" pane-border-status
}

stack() {
  pane=$1 client=$2
  read -r left width floating zoomed <<EOF
$(tmux display -p -t "$pane" '#{pane_left} #{pane_width} #{pane_floating_flag} #{window_zoomed_flag}')
EOF
  if [ "$floating" = 1 ]; then
    tmux display-message ${client:+-c "$client"} "A floating pane doesn't stack"
    return 0
  fi
  [ "$zoomed" = 1 ] && tmux resize-pane -Z -t "$pane"
  # The pane's column: the panes as wide as it that start where it does, from
  # the top, but floating panes and those already in a stack.
  members=$(tmux list-panes -t "$pane" -F '#{pane_top} #{pane_id} #{pane_left} #{pane_width} #{pane_floating_flag}#{@stack_head}#{@stack_members}' |
    awk -v l="$left" -v w="$width" '$3 == l && $4 == w && $5 == "0" { print $1, $2 }' | sort -n | awk '{ printf "%s%s", (NR > 1 ? " " : ""), $2 }')
  if [ "$members" = "$pane" ]; then
    # Alone in its column: a pane below to stack with, the one open.
    new=$(tmux split-window -v -t "$pane" -P -F '#{pane_id}') || return 0
    members="$pane $new" open=$new
  else
    open=$pane
  fi
  set -- $members
  rows=$#
  head=$(tmux split-window -v -b -d -l 1 -t "$open" -P -F '#{pane_id}' "exec sh '$dir/stack-header.sh'") || return 0
  set -- set -p -t "$head" @stack_members "$members" \; set -p -t "$head" @stack_open "$open" \; \
    set -w -t "$head" pane-border-indicators off
  for m in $members; do
    set -- "$@" \; set -p -t "$m" @stack_head "$head"
  done
  tmux "$@"
  for m in $members; do
    [ "$m" = "$open" ] || park "$m"
  done
  tmux resize-pane -t "$head" -y "$rows" \; select-pane -t "$open" \; wait-for -S stacks
}

unstack() {
  head=$1
  members=$(opt "$head" @stack_members) open=$(opt "$head" @stack_open)
  window=$(tmux display -p -t "$head" '#{window_id}')
  # Back in the column in their order: those before the open pane above it, in
  # order, those after it under it, from the last. Each comes in a line high,
  # taken from the open pane, which would otherwise halve at each; the column
  # is spread out evenly after.
  above='' below='' before=1
  for m in $members; do
    if [ "$m" = "$open" ]; then
      before=''
    elif alive "$m"; then
      if [ "$before" ]; then above="$above $m"; else below="$m $below"; fi
    fi
  done
  for m in $above; do tmux join-pane -d -b -v -l 1 -s "$m" -t "$open"; done
  for m in $below; do tmux join-pane -d -v -l 1 -s "$m" -t "$open"; done
  for m in $members; do tmux set -pu -t "$m" @stack_head 2>/dev/null; done
  borders "$window" "$head"
  tmux kill-pane -t "$head" \; select-layout -E -t "$open" \; select-pane -t "$open" \; wait-for -S stacks
}

toggle() {
  pane=$1 client=$2
  head=$(opt "$pane" @stack_head)
  [ "$(opt "$pane" @stack_members)" ] && head=$pane
  if [ "$head" ] && alive "$head"; then
    unstack "$head"
  else
    [ "$head" ] && tmux set -pu -t "$pane" @stack_head
    stack "$pane" "$client"
  fi
}

# The new pane opens under the open one, which folds, and comes after it.
add() {
  open=$1
  head=$(opt "$open" @stack_head)
  new=$(tmux split-window -v -t "$open" -P -F '#{pane_id}') || return 0
  members=''
  for m in $(opt "$head" @stack_members); do
    members="$members $m"
    [ "$m" = "$open" ] && members="$members $new"
  done
  set -- $members
  tmux set -p -t "$new" @stack_head "$head" \; set -p -t "$head" @stack_members "$*" \; \
    set -p -t "$head" @stack_open "$new"
  park "$open"
  tmux resize-pane -t "$head" -y "$#" \; select-pane -t "$new" \; wait-for -S stacks
}

open_pane() {
  pane=$1
  head=$(opt "$pane" @stack_head)
  open=$(opt "$head" @stack_open)
  if [ "$open" ] && [ "$pane" != "$open" ]; then
    tmux swap-pane -d -s "$pane" -t "$open" \; set -p -t "$head" @stack_open "$pane"
  fi
  tmux select-pane -t "$pane" \; wait-for -S stacks
}

# The header lists the folded panes back round the stack from the open one,
# then the open one (stack-header.sh): the line <line> from the top holds the
# pane <line> + 1 before it, and the last line the open pane, which a click
# there focuses.
click() {
  head=$1 line=$2
  open=$(opt "$head" @stack_open)
  set -- $(opt "$head" @stack_members)
  at=0 i=0
  for m in "$@"; do
    i=$((i + 1))
    [ "$m" = "$open" ] && at=$i
  done
  case $line in '' | *[!0-9]*) return 0 ;; esac
  [ "$at" != 0 ] && [ "$line" -lt $# ] || return 0
  if [ "$line" = $(($# - 1)) ]; then
    m=$open
  else
    eval "m=\${$(((at - 2 - line + 2 * $#) % $# + 1))}"
  fi
  open_pane "$m"
}

cycle() {
  pane=$1 by=$2
  # The window's panes in their order, a stack's in its header's place.
  set -- $(tmux list-panes -t "$pane" -F '#{pane_id}|#{@stack_head}|#{@stack_members}' |
    awk -F '|' '$2 != "" { next } $3 != "" { print $3; next } { print $1 }')
  at=0 i=0
  for p in "$@"; do
    i=$((i + 1))
    [ "$p" = "$pane" ] && at=$i
  done
  [ "$at" = 0 ] && return 0
  eval "target=\${$(((at - 1 + by + $#) % $# + 1))}"
  if [ "$(opt "$target" @stack_head)" ]; then
    open_pane "$target"
  else
    tmux select-pane -t "$target"
  fi
}

# A name of its own for the pane that closes: open_pane sets pane, as each
# function's variables are the script's.
close() {
  shut=$1 to=$2
  head=$(opt "$shut" @stack_head)
  prev='' next='' seen=''
  for m in $(opt "$head" @stack_members); do
    if [ "$m" = "$shut" ]; then
      seen=1
    elif [ "$seen" ]; then
      next=${next:-$m}
    else
      prev=$m
    fi
  done
  # M-w goes on to the next, M-W to the previous; with none that way, the
  # other.
  if [ "$to" = prev ]; then target=${prev:-$next}; else target=${next:-$prev}; fi
  [ "$target" ] && open_pane "$target"
  tmux kill-pane -t "$shut"
  sync "$head"
}

# The last pane of a stack back in the column, under the header, which goes.
# The header is killed last, the lock let go first: sync runs in the header's
# process group, which the kill hangs up.
dissolve() {
  head=$1 last=$2
  window=$(tmux display -p -t "$head" '#{window_id}')
  if [ "$last" ]; then
    folded "$last" && unfold "$last" "$head"
    tmux set -pu -t "$last" @stack_head \; select-pane -t "$last"
  fi
  borders "$window" "$head"
  rm -rf "$lockdir"
  tmux wait-for -S stacks \; kill-pane -t "$head"
}

sync() {
  head=$1
  # The members and the open one in one read: each step sets them together.
  state=$(tmux display -p -t "$head" '#{@stack_members}|#{@stack_open}' 2>/dev/null)
  members=${state%|*} open=${state##*|}
  [ "$members" ] || return 0
  panes=" $(tmux list-panes -a -F '#{pane_id}' | tr '\n' ' ')"
  kept='' next='' before='' passed=''
  for m in $members; do
    case $panes in
      *" $m "*)
        kept="$kept $m"
        # The one to open if the open pane closed: the next one, or the last
        # before it.
        if [ "$passed" ]; then next=${next:-$m}; else before=$m; fi
        ;;
    esac
    [ "$m" = "$open" ] && passed=1
  done
  set -- $kept
  if [ $# -le 1 ]; then
    dissolve "$head" "$1"
    return
  fi
  case " $* " in
    *" $open "*) ;;
    *)
      open=${next:-$before}
      unfold "$open" "$head"
      tmux set -p -t "$head" @stack_open "$open" \; select-pane -t "$open"
      ;;
  esac
  [ "$*" = "$members" ] || tmux set -p -t "$head" @stack_members "$*"
  read -r height zoomed <<EOF
$(tmux display -p -t "$head" '#{pane_height} #{window_zoomed_flag}')
EOF
  [ "$zoomed" = 1 ] || [ "$height" = $# ] || tmux resize-pane -t "$head" -y $#
}

# The header's own options say which pane is open while the header is still
# there, a header that stopped on its own; the open pane its process last saw
# may have folded since. The folded panes come back under the open pane, or
# under the header, in room it takes first, when the open one is gone; else
# the window is gone, and they go with it.
release() {
  head=$1 open=$(opt "$1" @stack_open)
  [ "$open" ] || open=$2
  folded=$(tmux list-panes -s -t =stacks -F '#{pane_id} #{@stack_head}' 2>/dev/null | awk -v h="$head" '$2 == h { print $1 }')
  # None folded: a step took the stack apart (unstack, dissolve) and put its
  # panes back itself. This runs as the header's process ends, after that
  # step, so spreading the window out now would undo what came since, such as
  # a split of the pane the stack left.
  [ "$folded" ] || return 0
  if [ "$open" ] && alive "$open" && ! folded "$open"; then
    anchor=$open
  elif alive "$head"; then
    anchor=$head
  else
    anchor=''
  fi
  for m in $folded; do
    if [ -z "$anchor" ]; then
      tmux kill-pane -t "$m"
    elif [ "$anchor" = "$open" ]; then
      tmux join-pane -d -v -l 1 -s "$m" -t "$open"
    else
      unfold "$m" "$head"
    fi
  done
  [ "$anchor" ] || return 0
  for m in $(opt "$head" @stack_members) $folded "$open"; do
    tmux set -pu -t "$m" @stack_head 2>/dev/null
  done
  tmux select-layout -E -t "$anchor"
  borders "$(tmux display -p -t "$anchor" '#{window_id}')" "$head"
}

lock
case $step in
  toggle) toggle "$@" ;;
  add) add "$@" ;;
  open) open_pane "$@" ;;
  click) click "$@" ;;
  cycle) cycle "$@" ;;
  close) close "$@" ;;
  sync) sync "$@" ;;
  release) release "$@" ;;
esac
exit 0
