#!/bin/sh
# Stacked panes (tools/stacks.conf): a stack is a column's panes, one
# open in the window and the others folded away. tmux keeps every pane of a
# window on screen, at least a line high, so a folded pane leaves the window:
# it waits in a window of the stacks session, which the bar and the session
# keys leave out, and swap-pane brings it back in the open pane's place, which
# tools/stacks.conf does alone (@stack_go: Ctrl+Tab, a click on a title, M-w). A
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
# that a layout or focus change touches (tools/stacks.conf). The steps:
#   toggle <pane> <client>    stack the pane's column, or unstack its stack
#   below <pane> [<dir> [<command>]]
#                             open a new pane under the pane (M-h): into its
#                             stack, or into a new one with it from a pane
#                             alone in its column, stacks being the default;
#                             a column of panes side by side gets it split off.
#                             It opens in <dir>, which tmux expands as a
#                             format (-c), or the session's directory without
#                             it: M-h passes the pane's, with any # doubled.
#                             With <command> it runs that command there, as
#                             leader cl opens a claude under the shell, and
#                             the restore of Claude's sessions each session
#                             of a stack after its first, and the shell
#                             without, as the restore opens the stack's
#                             other panes (claude.bash)
#   add <pane> [<dir> [<command>]]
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

# These steps and the header (stack-header.sh) are tmux-stack's, the same in
# Go (packages/tmux-stack), which the tmux wrapper puts on its server's PATH:
# this script and stack-header.sh hand over to it whole. They run their own
# shell for a server whose PATH hasn't it, one started before the rebuild
# that brought it, until it restarts or its PATH names it (tmux
# set-environment -g PATH), and for one whose environment sets TMUX_STACK to
# shell: tmux set-environment -g TMUX_STACK shell takes a running server back
# to the shell, and the tests run it so (tmux-stack-shell). A server's steps
# so all go one way; a header drawing in one when the switch came draws on in
# it until its stack ends. The shell goes once no server runs it and
# claude.bash, whose leader cl and restore of Claude's sessions run this
# script, calls tmux-stack itself.
if [ "${TMUX_STACK:-}" != shell ] && command -v tmux-stack >/dev/null 2>&1; then
  exec tmux-stack "$@"
fi

dir=${0%/*}
step=$1
shift

# One step at a time: a key's step and a header's sync can come at once, and
# each reads a stack and then changes it. The lock is flock's, on a file next
# to the server's socket, which $TMUX names, or the default server's without
# it, in a directory no other user can write to. A step holds it on fd 9 until
# it exits, and the system lets it go however the step ends, hung up with its
# header included, so no step can leave it behind. After 5 s a step goes on
# without it, and at once when the file can't be opened. A header's sync takes
# it only to change its stack (sync). The 5 s are whole: flock reads a
# fraction as the locale writes one, and refuses 0.5 where that is 0,5.
# A tmux call that can start a server (new-session, in fresh and stack, once
# the server went away during a step) closes fd 9 for it (9>&-): the server
# would keep the lock for as long as it runs.
# The lock was a directory, made with mkdir and holding its holder's pid,
# which a step that found that pid gone removed to take the lock itself: two
# steps that both found it so could both remove it, the second the lock the
# first had just taken, and both go on.
lock() {
  locked=1
  socket=${TMUX%%,*}
  [ "$socket" ] || socket=${TMUX_TMPDIR:-/tmp}/tmux-$(id -u)/default
  { command exec 9>>"$socket.stack.lock"; } 2>/dev/null || return 0
  flock -w 5 9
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

# What Alt+Shift+Z and M-h read, in one tmux call: the pane's options and
# geometry, then every pane of every session, a line each, its fields split
# at |, which no pane id, flag or option here holds: its id, 1 while it waits
# in the stacks session, its window, top, left and width, whether it floats,
# and its @stack_head, @stack_members and @stack_open. The pane's go to p_*,
# the lines to $looked_out, the panes in a session to $alive (lives), and
# whether the stacks session is up to $stacks_up; $looked names the pane.
# They read each with a call of its own: Alt+Shift+Z made 11 tmux calls to
# stack a column of three, ~51 ms with typed keys held back, and 16 to unstack
# it, ~78 ms, about 5 ms a call.
look() {
  looked_out=$(tmux display -p -t "$1" 'S|#{@stack_head}|#{@stack_members}|#{pane_left}|#{pane_width}|#{pane_height}|#{pane_floating_flag}|#{window_zoomed_flag}|#{window_id}|#{session_id}|#{window_index}' \; \
    list-panes -a -F 'P|#{pane_id}|#{==:#{session_name},stacks}|#{window_id}|#{pane_top}|#{pane_left}|#{pane_width}|#{pane_floating_flag}|#{@stack_head}|#{@stack_members}|#{@stack_open}' 2>/dev/null)
  looked=$1 alive=' ' stacks_up=''
  p_head='' p_members='' p_left='' p_width='' p_height='' p_floating='' p_zoomed='' p_window='' p_session='' p_index=''
  while IFS='|' read -r kind a b c d e f g h i j; do
    case $kind in
      S) p_head=$a p_members=$b p_left=$c p_width=$d p_height=$e p_floating=$f p_zoomed=$g p_window=$h p_session=$i p_index=$j ;;
      P)
        alive="$alive$a "
        [ "$b" != 1 ] || stacks_up=1
        ;;
    esac
  done <<EOF
$looked_out
EOF
}

# Whether <pane> was in a session at the last look.
lives() {
  case $alive in *" $1 "*) return 0 ;; esac
  return 1
}

# Put <id> into $col, a word <top>:<id> each, in the order of their tops.
place() {
  placed='' put=''
  for w in $col; do
    if [ -z "$put" ] && [ "${w%%:*}" -gt "$1" ]; then
      placed="$placed $1:$2" put=1
    fi
    placed="$placed $w"
  done
  [ "$put" ] || placed="$placed $1:$2"
  col=$placed
}

# A new pane, folded: a window opened in session <session> right after its
# window <index>, as a pane split off there would be, in <dir> (the session's
# directory without it) and with that session's environment, and moved to the
# stacks session in the same call, so that no client shows it there; with
# <command>, it runs that command there. The session is renumbered once the
# window has left (move-window -r), which takes the windows after <index> back
# to their numbers: opening the window moved them one up, and tmux skips
# renumber-windows for a move-window given -s, which would leave the number the
# window had empty. add and stack bring it in with swap-pane, as Ctrl+Tab
# opens a folded pane: split off the pane it opens under, the new pane showed
# at half that pane's height, then moved up under the header as that pane
# folded. The call that makes the stacks session closes the lock's fd 9
# (lock). Whether it is up comes from the step's look (stack, add), which both
# callers make first.
fresh() {
  fresh_dir=$3 fresh_cmd=$4
  set -- new-window -d -a -t "$1:$2" -P -F '#{pane_id}' ${fresh_dir:+-c "$fresh_dir"} ${fresh_cmd:+"$fresh_cmd"} \; \
    move-window -d -s "$1:$(($2 + 1))" -t =stacks: \; move-window -r -t "$1"
  if [ "$stacks_up" ]; then
    new=$(tmux "$@")
  else
    new=$(tmux new-session -d -s stacks -n hold 'sleep 60' \; "$@" \; kill-window -t =stacks:hold 9>&-)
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
# floats. Either new pane opens in <dir> and runs <command>, each when given
# (below).
stack() {
  pane=$1 client=$2 below=$3 run_dir=$4 run_cmd=$5
  [ "$looked" = "$pane" ] || look "$pane"
  [ "$p_window" ] || return 0
  if [ "$p_floating" = 1 ] && [ -z "$below" ]; then
    tmux display-message ${client:+-c "$client"} "A floating pane doesn't stack"
    return 0
  fi
  # Zoomed, the pane spans the window, and no pane would share its column:
  # the column is read once the window is unzoomed.
  if [ "$p_zoomed" = 1 ]; then
    tmux resize-pane -Z -t "$pane"
    look "$pane"
  fi
  # The pane's column: the panes of its window as wide as it that start where
  # it does, from the top, but floating panes and those already in a stack.
  col=''
  while IFS='|' read -r kind id _ win top left width floating phead pmembers _; do
    [ "$kind" = P ] && [ "$win" = "$p_window" ] && [ "$left" = "$p_left" ] && [ "$width" = "$p_width" ] &&
      [ "$floating$phead$pmembers" = 0 ] && place "$top" "$id"
  done <<EOF
$looked_out
EOF
  members=''
  for w in $col; do members="$members${members:+ }${w#*:}"; done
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
    new=$(fresh "$p_session" "$p_index" "$run_dir" "$run_cmd") || return 0
    active='#{P:#{?pane_active,#{pane_id},}}'
    tmux resize-window -t "$new" -x "$p_width" -y "$((p_height - 3))" \; \
      split-window -v -b -l 2 -t "$pane" "exec sh '$dir/stack-header.sh'" \; \
      set -p -t "$p_window" @stack_members "$pane $new" \; set -p -t "$p_window" @stack_open "$new" \; \
      set -w -t "$p_window" pane-border-indicators off \; set -Fp -t "$pane" @stack_head "$active" \; \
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
  # One call, as for a lone pane: the header, split off above the open pane,
  # is the window's active pane until the open pane is selected, and so what
  # the window's id names for a pane option and what the P loop finds for its
  # id; started in that call, it first reads the stack once the call is done.
  # The other panes fold away into windows of the stacks session, which, when
  # it isn't up, starts around a stand-in window, closed once they are in: a
  # session can't start without a window. It closes on its own once its last
  # pane leaves. The call closes the lock's fd 9 (lock).
  active='#{P:#{?pane_active,#{pane_id},}}'
  set -- split-window -v -b -l 1 -t "$open" "exec sh '$dir/stack-header.sh'" \; \
    set -p -t "$p_window" @stack_members "$members" \; set -p -t "$p_window" @stack_open "$open" \; \
    set -w -t "$p_window" pane-border-indicators off
  for m in $members; do
    set -- "$@" \; set -Fp -t "$m" @stack_head "$active"
  done
  [ "$stacks_up" ] || set -- "$@" \; new-session -d -s stacks -n hold 'sleep 60'
  for m in $members; do
    [ "$m" = "$open" ] || set -- "$@" \; break-pane -d -s "$m" -t =stacks:
  done
  [ "$stacks_up" ] || set -- "$@" \; kill-window -t =stacks:hold
  tmux "$@" \; resize-pane -t "$p_window" -y "$rows" \; select-pane -t "$open" 9>&-
}

# The stack read at the last look (toggle) back in the column. The header's
# row there holds its members and open pane, and the rows of the window's
# other headers say whether its border options go (borders).
unstack() {
  head=$1
  members='' open='' window='' others=' '
  while IFS='|' read -r kind id _ win _ _ _ _ _ pmembers popen; do
    [ "$kind" = P ] || continue
    if [ "$id" = "$head" ]; then
      members=$pmembers open=$popen window=$win
    elif [ "$pmembers" ]; then
      others="$others$win "
    fi
  done <<EOF
$looked_out
EOF
  # Back in the column in their order: those before the open pane above it, in
  # order, those after it under it, from the last. Each comes in a line high,
  # taken from the open pane, which would otherwise halve at each; the column
  # is spread out evenly after. All in one call, which a failing command would
  # stop: a member gone at the look is left out, and with the open pane gone
  # nothing joins it.
  above='' below='' before=1
  for m in $members; do
    if [ "$m" = "$open" ]; then
      before=''
    elif lives "$m"; then
      if [ "$before" ]; then above="$above $m"; else below="$m $below"; fi
    fi
  done
  set --
  if lives "$open"; then
    for m in $above; do
      set -- "$@" join-pane -d -b -v -l 1 -s "$m" -t "$open" \;
    done
    for m in $below; do
      set -- "$@" join-pane -d -v -l 1 -s "$m" -t "$open" \;
    done
  fi
  for m in $members; do
    lives "$m" && set -- "$@" set -pu -t "$m" @stack_head \;
  done
  case $others in
    *" $window "*) ;;
    *) set -- "$@" set -wu -t "$window" pane-border-indicators \; set -wu -t "$window" pane-border-status \; ;;
  esac
  tmux "$@" kill-pane -t "$head" \; select-layout -E -t "$open" \; select-pane -t "$open"
}

toggle() {
  pane=$1 client=$2
  look "$pane"
  head=$p_head
  [ "$p_members" ] && head=$pane
  if [ "$head" ] && lives "$head"; then
    unstack "$head"
  else
    if [ "$head" ]; then
      tmux set -pu -t "$pane" @stack_head
      looked=''
    fi
    stack "$pane" "$client"
  fi
}

# M-h. Stacks are the default: in a stack the new pane goes into it, and from
# a pane alone in its column it makes a stack of the two (stack). The new pane
# opens in <dir>, the pane's own from M-h, and runs <command>, each when given.
below() {
  pane=$1
  look "$pane"
  head=$p_head
  if [ "$head" ] && lives "$head"; then
    add "$pane" "$2" "$3"
  else
    if [ "$head" ]; then
      tmux set -pu -t "$pane" @stack_head
      looked=''
    fi
    stack "$pane" '' below "$2" "$3"
  fi
}

# The new pane opens under the open one, which folds, and comes after it. It
# opens folded (fresh) and comes in in the open pane's place as Ctrl+Tab
# opens one, in the call that makes the header a line higher, its window
# first made the size the open pane then has. A call that fails takes the new
# pane back. The new pane opens in <dir> and runs <command>, each when given.
# The open pane, its header and the stack's members come from the look that
# M-h starts with (below), the members from the header's row: with the call
# that makes the new pane and the one that brings it in, three tmux calls. It
# made six, ~35 ms with typed keys held back, reading each of these again.
add() {
  open=$1
  [ "$looked" = "$open" ] || look "$open"
  head=$p_head stacked=''
  while IFS='|' read -r kind id _ _ _ _ _ _ _ pmembers _; do
    [ "$kind" = P ] && [ "$id" = "$head" ] && stacked=$pmembers
  done <<EOF
$looked_out
EOF
  new=$(fresh "$p_session" "$p_index" "$2" "$3") || return 0
  members=''
  for m in $stacked; do
    members="$members $m"
    [ "$m" = "$open" ] && members="$members $new"
  done
  set -- $members
  tmux resize-pane -t "$head" -y "$#" \; resize-window -t "$new" -x "$p_width" -y "$((p_height - 1))" \; \
    swap-pane -d -s "$new" -t "$open" \; set -p -t "$new" @stack_head "$head" \; \
    set -p -t "$head" @stack_members "$*" \; set -p -t "$head" @stack_open "$new" \; \
    select-pane -t "$new" \; set-hook -E "@stack$head" || tmux kill-pane -t "$new"
}

# The last pane of a stack back in the column, under the header, which goes.
# The header is killed last: sync runs in the header's process group, which
# the kill hangs up, and the lock goes with it. It was let go first while it
# was a directory, which a sync hung up would have left behind.
dissolve() {
  head=$1 last=$2
  window=$(tmux display -p -t "$head" '#{window_id}')
  if [ "$last" ]; then
    folded "$last" && unfold "$last" "$head"
    tmux set -pu -t "$last" @stack_head \; select-pane -t "$last"
  fi
  borders "$window" "$head"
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
