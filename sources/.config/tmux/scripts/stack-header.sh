#!/bin/sh
# A stack's header (stack.sh), the pane it runs in: the titles of the stack's
# panes, one per line, the open pane's last, right above it, and the folded
# ones above that, going back round the stack from the open pane: the previous
# pane's at the top, the next pane's right above the open pane's. In a window
# that holds only the stack, Ctrl+Tab opens the folded pane on the line above
# the open one's, sending the pane it leaves to the top, and Ctrl+Shift+Tab
# the top line. Each title starts with its pane's number, its place in the
# stack from 1, as a window's name in the window list starts with the window's,
# and is drawn as tmux draws a title on a border, in pane-border-style's colour
# with the text in the window list's grey, the open pane's white while it has
# the focus. @stack_working says whether a folded pane is a working Claude,
# which the window list marks. A working Claude's title gets a * after it, in
# the session's colour, as a window's name does in the window list; it doesn't
# breathe as that one does: the header draws only when a hook signals, and
# frames of its own couldn't keep step with the bar's, which tmux times on a
# clock a script can't read. A title is @stack_title_format. Before each
# draw stack.sh sync brings the stack in line with its panes, and may end it,
# and this pane with it; then the header waits for a hook to signal the stacks
# channel (a title, a layout or the focus changed, a pane exited), a wait it
# starts before it reads the stack, and draws again.
dir=${0%/*}
self=$TMUX_PANE
open=''
# Folded panes would be stranded without their header: given back to the
# window, or closed with it.
trap 'sh "$dir/stack.sh" release "$self" "$open"' EXIT
trap 'exit 0' HUP INT TERM
# No cursor, and a line too long for the pane is cut at its edge.
printf '\033[?25l\033[?7l'
hex=$(tmux show -gv pane-border-style | sed -n 's/.*fg=#\([0-9a-fA-F]\{6\}\).*/\1/p')
if [ "$hex" ]; then
  line=$(printf '\\033[38;2;%d;%d;%dm' "0x${hex%????}" "0x$(echo "$hex" | cut -c3-4)" "0x${hex#????}")
else
  line='\033[39m'
fi
fill=$(printf '%300s' '' | sed 's/ /─/g')
armed=0
while :; do
  # The next signal is waited for before the stack is read, not once it is
  # drawn: wait-for -S marks a channel no one waits on, and a second signal
  # unmarks it, so two changes that came while the header drew (a split-window
  # and a select-pane, say) would leave it drawn as before. The waiter sets
  # @stack_armed in the command that starts its wait, which tmux runs with no
  # hook between the two, and the stack is read once that shows, or once the
  # waiter has ended. In the background, waited for: the shell runs a trap only
  # once the command it waits on ends, and wait ends as a hangup comes, which
  # the wait-for doesn't.
  armed=$((armed + 1))
  tmux set -p -t "$self" @stack_armed "$armed" \; wait-for stacks &
  waiter=$!
  sh "$dir/stack.sh" sync "$self"
  # The stack, this pane's height, its session's colour and every pane's
  # title, in two calls.
  while
    state=$(tmux display -p -t "$self" '#{@stack_armed}|#{@stack_members}|#{@stack_open}|#{pane_height}|#{@stack_working}|#{@color}') || exit 0
    [ "${state%%|*}" != "$armed" ] && kill -0 "$waiter" 2>/dev/null
  do
    sleep 0.01
  done
  state=${state#*|}
  members=${state%%|*} state=${state#*|}
  open=${state%%|*} state=${state#*|}
  height=${state%%|*} state=${state#*|}
  working=${state%%|*} colour=${state#*|}
  # The * in the session's colour, as the window list's at its brightest, or
  # in the bar's grey for a session past the eight colours, which has none.
  colour=${colour#\#}
  case $colour in
    [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) ;;
    *) colour=7a7c9e ;;
  esac
  green=${colour#??}
  star="\\033[38;2;$((0x${colour%????}));$((0x${green%??}));$((0x${colour#????}))m"
  out=$(tmux list-panes -a -F '#{pane_id}|#{pane_active}|#{?#{E:@claude_working_pane},1,}|#{E:@stack_title_format}' |
    awk -F '|' -v members="$members" -v open="$open" -v height="$height" -v line="$line" -v text='\033[38;2;122;124;158m' -v white='\033[38;2;255;255;255m' -v star="$star" -v fill="$fill" '
      # A pane'"'"'s title, with a * after it while its Claude works.
      function titled(p,    t) {
        t = title[p]
        if (!busy[p]) return t
        sub(/ $/, "", t)
        return t star "* "
      }
      {
        active[$1] = $2
        busy[$1] = $3
        t = $0
        sub(/^[^|]*\|[^|]*\|[^|]*\|/, "", t)
        title[$1] = t
      }
      END {
        n = split(members, m, " ")
        # Back round the stack from the open pane (k): the one before it at
        # the top, the one before that under it, and so on to the one after
        # it, right above the open pane title, the last line. An open pane
        # missing from the stack leaves them all, the last at the top, and no
        # open line.
        for (k = 1; k <= n; k++) if (m[k] == open) break
        rows = n - (k <= n)
        for (i = 1; i <= rows; i++) {
          j = ((k - 1 - i) % n + n) % n + 1
          printf "\033[%d;1H%s──%s %d%s%s%s", i, line, text, j, titled(m[j]), line, fill
          if (busy[m[j]]) working = 1
        }
        if (k <= n) {
          rows++
          printf "\033[%d;1H%s──%s %d%s%s%s", rows, line, active[open] ? white : text, k, titled(open), line, fill
        }
        # The lines a longer list left under these go, from the line after the
        # last on, while the pane still has them: an erase from the last line
        # would take the cell under the cursor, the last of that line.
        if (rows < height) printf "\033[%d;1H\033[J", rows + 1
        printf "\n%s\n", working
      }')
  {
    IFS= read -r draw
    IFS= read -r busy
  } <<EOF
$out
EOF
  printf '%s' "$draw"
  [ "$busy" = "$working" ] || tmux set -p -t "$self" @stack_working "$busy"
  wait "$waiter" || exit 0
done
