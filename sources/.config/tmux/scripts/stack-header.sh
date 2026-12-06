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
# clock a script can't read. A title is @stack_title_format. The header reads
# the stack in the tmux call that starts its wait for a hook to signal the
# stacks channel (a title, a layout or the focus changed, a pane exited),
# draws it, and reads it again once a hook signals; a stack the read finds out
# of line with its panes goes to stack.sh sync first, which brings it in line,
# and may end it, and this pane with it.
dir=${0%/*}
self=$TMUX_PANE
open='' tmp=''
# Folded panes would be stranded without their header: given back to the
# window, or closed with it.
trap '[ -z "$tmp" ] || rm -rf "$tmp"; sh "$dir/stack.sh" release "$self" "$open"' EXIT
trap 'exit 0' HUP INT TERM
# The reads come through a fifo (below), in a directory of the header's own.
tmp=$(mktemp -d "${TMPDIR:-/tmp}/stack-header.XXXXXX") && mkfifo "$tmp/reads" || exit 1
# No cursor, and a line too long for the pane is cut at its edge.
printf '\033[?25l\033[?7l'
hex=$(tmux show -gv pane-border-style | sed -n 's/.*fg=#\([0-9a-fA-F]\{6\}\).*/\1/p')
if [ "$hex" ]; then
  line=$(printf '\\033[38;2;%d;%d;%dm' "0x${hex%????}" "0x$(echo "$hex" | cut -c3-4)" "0x${hex#????}")
else
  line='\033[39m'
fi
fill=$(printf '%300s' '' | sed 's/ /─/g')
synced=''
while :; do
  # One tmux call reads the stack, this pane's height, its session's colour
  # and every pane's title, then waits for the next signal. tmux runs a call's
  # commands in one go, with no hook between them, so a change after the read
  # signals a wait that has started: wait-for -S marks a channel no one waits
  # on, and a second signal unmarks it, so a wait started once the header had
  # drawn would miss two changes that came while it drew (a split-window and
  # a select-pane, say), and leave it drawn as before. tmux sends the reads
  # through the fifo as it holds the call for the wait, up to the line "."
  # that ends them. In the background, waited for: the shell runs a trap only
  # once the command it waits on ends, and wait ends as a hangup comes, which
  # the wait-for doesn't.
  # A draw took a stack.sh sync and five tmux calls, two of them sync's, ~50
  # ms, and set an option, @stack_armed, which redraws every client: a header
  # showed a switch ~60 ms after the key, ~110 ms with four stacks, each
  # header drawing for it, where it now takes ~25 and ~45 ms.
  tmux display -p -t "$self" '#{@stack_members}|#{@stack_open}|#{pane_height}|#{window_zoomed_flag}|#{@stack_working}|#{@color}' \; \
    list-panes -a -F '#{pane_id}|#{pane_active}|#{?#{E:@claude_working_pane},1,}|#{E:@stack_title_format}' \; \
    display -p . \; wait-for stacks >"$tmp/reads" &
  waiter=$!
  out=$(awk -F '|' -v line="$line" -v text='\033[38;2;122;124;158m' -v white='\033[38;2;255;255;255m' -v fill="$fill" '
      # #rrggbb as r;g;b.
      function rgb(c,    h, i, s) {
        h = "0123456789abcdef"
        c = tolower(c)
        for (i = 2; i <= 6; i += 2)
          s = s sprintf("%s%d", i > 2 ? ";" : "", (index(h, substr(c, i, 1)) - 1) * 16 + index(h, substr(c, i + 1, 1)) - 1)
        return s
      }
      # A pane'"'"'s title, with a * after it while its Claude works.
      function titled(p,    t) {
        t = title[p]
        if (!busy[p]) return t
        sub(/ $/, "", t)
        return t star "* "
      }
      # The stack, this pane'"'"'s height, whether its window is zoomed,
      # @stack_working and the session'"'"'s colour.
      NR == 1 {
        members = $1
        open = $2
        height = $3
        zoomed = $4
        was = $5
        # The * in the session'"'"'s colour, as the window list'"'"'s at its
        # brightest, or in the bar'"'"'s grey for a session past the eight
        # colours, which has none.
        colour = $6
        if (colour !~ /^#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$/) colour = "#7a7c9e"
        star = "\033[38;2;" rgb(colour) "m"
        next
      }
      $0 == "." {
        ended = 1
        exit
      }
      {
        alive[$1] = 1
        active[$1] = $2
        busy[$1] = $3
        t = $0
        sub(/^[^|]*\|[^|]*\|[^|]*\|/, "", t)
        title[$1] = t
      }
      END {
        # No ".": the call failed, as it does once this pane is gone.
        if (!ended) exit 1
        n = split(members, m, " ")
        # Out of line: a member closed, the open one among them, a stack down
        # to one pane, or a header not as high as its stack has panes, the
        # check stack.sh sync starts with.
        kept = ""
        for (i = 1; i <= n; i++)
          if (m[i] in alive) {
            kept = kept (kept == "" ? "" : " ") m[i]
            count++
            if (m[i] == open) here = 1
          }
        unsynced = members != "" && !(count >= 2 && here && kept == members && (zoomed == 1 || height == count))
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
        printf "\n%s\n%s\n%s\n%s\n", working, was, open, unsynced ? 1 : ""
      }' <"$tmp/reads") || exit 0
  {
    IFS= read -r draw
    IFS= read -r busy
    IFS= read -r working
    IFS= read -r open
    IFS= read -r unsynced
  } <<EOF
$out
EOF
  # A stack out of line goes to stack.sh sync and is read again at once, its
  # wait given up, since what sync changes need not signal; once, so that a
  # stack sync leaves as it is gets drawn all the same.
  if [ "$unsynced" ] && [ -z "$synced" ]; then
    kill "$waiter" 2>/dev/null
    wait "$waiter"
    synced=1
    sh "$dir/stack.sh" sync "$self"
    continue
  fi
  synced=''
  printf '%s' "$draw"
  [ "$busy" = "$working" ] || tmux set -p -t "$self" @stack_working "$busy"
  wait "$waiter" || exit 0
done
