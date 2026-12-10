#!/bin/sh
# Stacked panes (tmux.conf, Stacked panes): a stack is a column's panes, one
# open in the window and the others folded away. tmux keeps every pane of a
# window on screen, at least a line high, so a folded pane leaves the window:
# it waits in a window of the stacks session, which the bar and the session
# keys leave out, and swap-pane brings it back in the open pane's place, which
# tmux.conf does alone (@stack_go: Ctrl+Tab, a click on a title, M-w). A
# header pane above the open one lists the stack's titles, one per line, as
# many lines as the stack has panes: the open pane's on the middle line, the
# lower of the two middle ones with an even count (in a stack of two the
# last, right above it), the previous pane's right above it, the next pane's
# right under it, and the others on round the stack from those, each led by
# its number, its place in the stack (stack-header.sh). It holds the stack in
# its pane options:
#   @stack_members  the stack's panes in their order, the open one among them
#   @stack_open     the one open in the window, right under the header
#   @stack_working  1 while a folded pane is a working Claude, which the window
#                   list marks (@claude_working)
# Each member names its header in @stack_head. A step fires the event of the
# header whose stack it changed, @stack<header> (set-hook -E), which that
# header waits for to draw again (wait-for -E); tmux's hooks wake the headers
# that a layout or focus change touches (tmux.conf). The steps:
#   toggle <pane> <client>    stack the pane's column, or unstack its stack
#   below <pane> [<dir> <command>]
#                             open a new pane under the pane (M-h): into its
#                             stack, or into a new one with it from a pane
#                             alone in its column, stacks being the default;
#                             a column of panes side by side gets it split off.
#                             With <dir> and <command> it runs that command
#                             there, as the restore of Claude's sessions opens
#                             each pane of a stack after its first (claude.bash)
#   add <pane> [<dir> <command>]
#                             open a new pane into the pane's stack
#   sync <header>             bring a stack in line with its panes: forget the
#                             closed ones, open another when the open one
#                             closed, unstack a stack left with one, and keep
#                             the header as high as the stack has panes (the
#                             header runs it when a draw finds its stack out
#                             of line)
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
# the next. After 5 s a step goes on without it. A header's sync takes it only
# to change its stack (sync).
lock() {
  locked=1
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

# A new pane, folded: a window opened in session <session> right after its
# window <index>, as a pane split off there would be, in the same directory
# and with that session's environment, and moved to the stacks session in the
# same call, so that no client shows it there; with <dir> and <command>, it
# runs that command there. add and stack bring it in with swap-pane, as
# Ctrl+Tab opens a folded pane: split off the pane it opens under, the new
# pane showed at half that pane's height, then moved up under the header as
# that pane folded.
fresh() {
  fresh_dir=$3 fresh_cmd=$4
  set -- new-window -d -a -t "$1:$2" -P -F '#{pane_id}' ${fresh_dir:+-c "$fresh_dir"} ${fresh_cmd:+"$fresh_cmd"} \; \
    move-window -d -s "$1:$(($2 + 1))" -t =stacks:
  if tmux has-session -t =stacks 2>/dev/null; then
    new=$(tmux "$@")
  else
    new=$(tmux new-session -d -s stacks -n hold 'sleep 60' \; "$@" \; kill-window -t =stacks:hold)
  fi || {
    # The window stays in the session if the move failed, as it does once the
    # stacks session closed since it was looked for.
    [ -z "$new" ] || tmux kill-pane -t "$new"
    return 1
  }
  echo "$new"
}

# Unset pane-border-indicators in <window> unless a header other than <header>
# is left in it, and pane-border-status, which stacks set before their titles
# moved into the header.
borders() {
  tmux list-panes -t "$1" -F '#{pane_id} #{@stack_members}' | awk -v h="$2" '$1 != h && NF > 1 { found = 1 } END { exit !found }' ||
    tmux set -wu -t "$1" pane-border-indicators \; set -wu -t "$1" pane-border-status
}

# Stack the pane's column, the pane open; a pane alone in its column stacks
# with a new pane below, the one open. With <below> (M-h), the pane gets a new
# pane under it instead when its column holds others, side by side, or when it
# floats. Either new pane runs <command> in <dir> when given (below).
stack() {
  pane=$1 client=$2 below=$3 run_dir=$4 run_cmd=$5
  read -r left width height floating zoomed window session index <<EOF
$(tmux display -p -t "$pane" '#{pane_left} #{pane_width} #{pane_height} #{pane_floating_flag} #{window_zoomed_flag} #{window_id} #{session_id} #{window_index}')
EOF
  if [ "$floating" = 1 ] && [ -z "$below" ]; then
    tmux display-message ${client:+-c "$client"} "A floating pane doesn't stack"
    return 0
  fi
  # Zoomed, the pane spans the window, and no pane would share its column:
  # the column is read once the window is unzoomed.
  if [ "$zoomed" = 1 ]; then
    read -r left width height <<EOF
$(tmux resize-pane -Z -t "$pane" \; display -p -t "$pane" '#{pane_left} #{pane_width} #{pane_height}')
EOF
  fi
  # The pane's column: the panes as wide as it that start where it does, from
  # the top, but floating panes and those already in a stack.
  members=$(tmux list-panes -t "$pane" -F '#{pane_top} #{pane_id} #{pane_left} #{pane_width} #{pane_floating_flag}#{@stack_head}#{@stack_members}' |
    awk -v l="$left" -v w="$width" '$3 == l && $4 == w && $5 == "0" { print $1, $2 }' | sort -n | awk '{ printf "%s%s", (NR > 1 ? " " : ""), $2 }')
  if [ "$members" = "$pane" ]; then
    # Alone in its column: a pane below to stack with, the one open. It opens
    # folded (fresh) and comes in in the pane's place as the pane folds, in
    # the call that splits the header off above the pane, so that the window
    # goes from the pane to the stack at once; its window is first made the
    # size the pane has under a header two lines high. In that call the
    # header, split off, is the window's active pane until the open pane is
    # selected, and so what the window's id names for a pane option, and
    # what the P loop finds for its id. A call that fails takes the new pane
    # back. The header, started in that call, first reads the stack once the
    # call is done, and so needs no event.
    new=$(fresh "$session" "$index" "$run_dir" "$run_cmd") || return 0
    active='#{P:#{?pane_active,#{pane_id},}}'
    tmux resize-window -t "$new" -x "$width" -y "$((height - 3))" \; \
      split-window -v -b -l 2 -t "$pane" "exec sh '$dir/stack-header.sh'" \; \
      set -p -t "$window" @stack_members "$pane $new" \; set -p -t "$window" @stack_open "$new" \; \
      set -w -t "$window" pane-border-indicators off \; set -Fp -t "$pane" @stack_head "$active" \; \
      swap-pane -d -s "$new" -t "$pane" \; set -Fp -t "$new" @stack_head "$active" \; \
      select-pane -t "$new" || tmux kill-pane -t "$new"
    return 0
  elif [ "$below" ]; then
    # A column Alt+Shift+Z unstacked, or a floating pane, which is in none:
    # the pane below splits off, 8 lines high, as before stacks were the
    # default.
    tmux split-window -v -l 8 -t "$pane" ${run_dir:+-c "$run_dir"} ${run_cmd:+"$run_cmd"}
    return 0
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
  tmux resize-pane -t "$head" -y "$rows" \; select-pane -t "$open" \; set-hook -E "@stack$head"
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
  tmux kill-pane -t "$head" \; select-layout -E -t "$open" \; select-pane -t "$open"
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

# M-h. Stacks are the default: in a stack the new pane goes into it, and from
# a pane alone in its column it makes a stack of the two (stack). The new pane
# runs <command> in <dir> when given.
below() {
  pane=$1
  head=$(opt "$pane" @stack_head)
  if [ "$head" ] && alive "$head"; then
    add "$pane" "$2" "$3"
  else
    [ "$head" ] && tmux set -pu -t "$pane" @stack_head
    stack "$pane" '' below "$2" "$3"
  fi
}

# The new pane opens under the open one, which folds, and comes after it. It
# opens folded (fresh) and comes in in the open pane's place as Ctrl+Tab
# opens one, in the call that makes the header a line higher, its window
# first made the size the open pane then has. A call that fails takes the new
# pane back. The new pane runs <command> in <dir> when given.
add() {
  open=$1
  read -r width height session index head <<EOF
$(tmux display -p -t "$open" '#{pane_width} #{pane_height} #{session_id} #{window_index} #{@stack_head}')
EOF
  new=$(fresh "$session" "$index" "$2" "$3") || return 0
  members=''
  for m in $(opt "$head" @stack_members); do
    members="$members $m"
    [ "$m" = "$open" ] && members="$members $new"
  done
  set -- $members
  tmux resize-pane -t "$head" -y "$#" \; resize-window -t "$new" -x "$width" -y "$((height - 1))" \; \
    swap-pane -d -s "$new" -t "$open" \; set -p -t "$new" @stack_head "$head" \; \
    set -p -t "$head" @stack_members "$*" \; set -p -t "$head" @stack_open "$new" \; \
    select-pane -t "$new" \; set-hook -E "@stack$head" || tmux kill-pane -t "$new"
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
  tmux kill-pane -t "$head"
}

sync() {
  head=$1
  # The members and the open one in one read, as each step sets them
  # together, and the header's height.
  state=$(tmux display -p -t "$head" '#{@stack_members}|#{@stack_open}|#{pane_height}|#{window_zoomed_flag}' 2>/dev/null)
  members=${state%%|*} state=${state#*|}
  open=${state%%|*} state=${state#*|}
  height=${state%%|*} zoomed=${state#*|}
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
  case " $* " in *" $open "*) gone='' ;; *) gone=1 ;; esac
  # The header checks the same before it runs sync, but a step may have put
  # the stack in line since its read: then sync changes nothing and takes no
  # lock, which the headers of every stack, each syncing at each signal, once
  # took in turn, each waiting 0.1 s at least for the one before. A change is
  # made under the lock, from the stack read again, as a step may be changing
  # it.
  if [ $# -ge 2 ] && [ -z "$gone" ] && [ "$*" = "$members" ] && { [ "$zoomed" = 1 ] || [ "$height" = $# ]; }; then
    return 0
  fi
  if [ -z "$locked" ]; then
    lock
    sync "$head"
    return
  fi
  if [ $# -le 1 ]; then
    dissolve "$head" "$1"
    return
  fi
  if [ "$gone" ]; then
    open=${next:-$before}
    unfold "$open" "$head"
    tmux set -p -t "$head" @stack_open "$open" \; select-pane -t "$open"
  fi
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

# A header's sync takes the lock itself, only to change its stack.
[ "$step" = sync ] || lock
case $step in
  toggle) toggle "$@" ;;
  below) below "$@" ;;
  add) add "$@" ;;
  sync) sync "$@" ;;
  release) release "$@" ;;
esac
exit 0
