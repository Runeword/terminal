#!/bin/sh
# A stack's header (stack.sh), the pane it runs in: the titles of the stack's
# panes, one per line, in the stack's order from the top, as its panes were
# in the column, round the stack: the open pane's on the middle line, the
# previous pane's right above it and the next pane's right under it, the
# others going on round the stack from those, up from the previous and down
# from the next. With an even count the open pane's is the lower of the two
# middle lines: in a stack of two, the last, right above the open pane. In a
# window that holds only the stack, Ctrl+Tab opens the folded pane on the
# line under the open one's, the top line in a stack of two, and
# Ctrl+Shift+Tab the one on the line above it, each title going a line up or
# down, round the list, as Ctrl+Tab goes down a column of panes unstacked.
# The list went the other way, the next pane's title right above the open
# pane's, so that Ctrl+Tab went up it, the inverse of the column. The open
# pane's title was the last line in a stack of any size, the folded ones'
# going back round the stack above it, the previous pane's at the top, where
# Ctrl+Tab sent the pane it left. Each title starts with its pane's number,
# its place in the stack from 1, as a window's name in the window list starts
# with the window's, and is drawn plain, in the window list's grey, the open
# pane's white while it has the focus; it was drawn as tmux draws a title on
# a border, a line in pane-border-style's colour before and after it, to the
# pane's edge, as the titles were when tmux drew them. @stack_working says
# whether a folded pane is a working Claude, which the window list marks. A
# working Claude's title gets a * after it, in the session's colour, as a
# window's name does in the window list; it doesn't breathe as that one does:
# the header draws only when its event comes, and frames of its own couldn't
# keep step with the bar's, which tmux times on a clock a script can't read.
# A title is @stack_title_format. The header reads the stack in the tmux call
# that starts its wait for its event, @stack<its pane id>, which tmux's hooks
# and stack.sh's steps fire for a change to its stack (a title, a layout or
# the focus changed, a pane exited), draws it, and reads it again once the
# event comes; a stack the read finds out of line with its panes goes to
# stack.sh sync first, which brings it in line, and may end it, and this pane
# with it.
# It is tmux-stack's header, the same in Go, wherever the tmux server's PATH
# has it and TMUX_STACK isn't shell (stack.sh says when this shell runs
# instead).
if [ "${TMUX_STACK:-}" != shell ] && command -v tmux-stack >/dev/null 2>&1; then
  exec tmux-stack header
fi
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
synced=''
while :; do
  # One tmux call reads the stack, this pane's height, its session's colour
  # and every pane's title, then waits for the header's event. tmux runs a
  # call's commands in one go, with no hook between them, so a change after
  # the read fires the event for a wait that has started; tmux keeps no event
  # that no one waits for, so a wait started once the header had drawn would
  # miss a change that came while it drew (a split-window and a select-pane,
  # say), and leave it drawn as before. tmux sends the reads through the fifo
  # as it holds the call for the wait, up to the line "." that ends them. In
  # the background, waited for: the shell runs a trap only once the command
  # it waits on ends, and wait ends as a hangup comes, which the wait-for
  # doesn't.
  # A draw took a stack.sh sync and five tmux calls, two of them sync's, ~50
  # ms, and set an option, @stack_armed, which redraws every client: a header
  # showed a switch ~60 ms after the key, ~110 ms with four stacks, each
  # header drawing for it; it now takes ~15 ms, ~20 with four stacks and ~25
  # with eight, one header drawing once (in a sandbox where a process takes
  # ~5 ms to start).
  tmux display -p -t "$self" '#{@stack_members}|#{@stack_open}|#{pane_height}|#{window_zoomed_flag}|#{@stack_working}|#{@color}' \; \
    list-panes -a -F '#{pane_id}|#{pane_active}|#{?#{E:@claude_working_pane},1,}|#{E:@stack_title_format}' \; \
    display -p . \; wait-for -E "@stack$self" >"$tmp/reads" &
  waiter=$!
  out=$(awk -F '|' -v text='\033[38;2;122;124;158m' -v white='\033[38;2;255;255;255m' '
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
        # The open pane (k) on line mid, the middle one, or the lower of the
        # two in the middle, the last in a stack of two; each line a pane
        # further on round the stack than the line above it: the previous
        # pane right above the open one, the one before it above that, and
        # the next pane right under it. An open pane missing from the stack
        # leaves them all in their order, the first at the top, and no open
        # line (mid 0).
        # Each line is erased first, from its start, so that a shorter title
        # leaves nothing of the one it replaces: an erase after the title
        # would take a last column it reached.
        for (k = 1; k <= n; k++) if (m[k] == open) break
        mid = (k <= n) ? int(n / 2) + 1 : 0
        for (i = 1; i <= n; i++) {
          j = mid ? ((k - 1 + i - mid) % n + n) % n + 1 : i
          printf "\033[%d;1H\033[2K%s %d%s", i, (i == mid && active[open]) ? white : text, j, titled(m[j])
          if (i != mid && busy[m[j]]) working = 1
        }
        # The lines a longer list left under these go, from the line after the
        # last on, while the pane still has them: an erase from the last line
        # would take the cell under the cursor, the last of that line.
        if (n < height) printf "\033[%d;1H\033[J", n + 1
        printf "\n%s\n%s\n%s\n%s\n%s|%s|%s|%s\n", working, was, open, unsynced ? 1 : "", members, open, height, zoomed
      }' <"$tmp/reads") || exit 0
  {
    IFS= read -r draw
    IFS= read -r busy
    IFS= read -r working
    IFS= read -r open
    IFS= read -r unsynced
    IFS= read -r state
  } <<EOF
$out
EOF
  # A stack out of line goes to stack.sh sync and is read again at once, its
  # wait given up, since what sync changes need not fire an event; and again
  # only if it changed since that sync began, so that a stack sync leaves as
  # it is gets drawn all the same. A change made while sync ran, a key
  # pressed then, fired an event no one waited for, which tmux dropped: the
  # read that follows is all that sees it.
  if [ "$unsynced" ] && [ "$state" != "$synced" ]; then
    kill "$waiter" 2>/dev/null
    wait "$waiter"
    synced=$state
    sh "$dir/stack.sh" sync "$self"
    continue
  fi
  synced=''
  printf '%s' "$draw"
  [ "$busy" = "$working" ] || tmux set -p -t "$self" @stack_working "$busy"
  wait "$waiter" || exit 0
done
