#!/bin/sh
# Alt+/ (tools/search.conf) runs this in a popup: a fuzzy search through the text of
# every pane, its scrollback included, which goes to the line picked.
#
# Each row of the list is a line of a pane, after its window as the status bar
# shows it (number and name). The current pane's lines come first, then the
# other panes' by when their window last had output; each pane's newest lines
# first, and each text once, where it was last printed, blank lines left out.
# A line that wrapped on screen is one row, whole: capture-pane -F flags each
# screen row that goes on into the next with a W, and -N -T keep the spaces a
# row ends with where it wrapped. The query matches the lines, not the windows.
#
# The preview shows the line in its pane, highlighted, among the lines around
# it. Enter switches to the pane, puts it in copy mode with the line in the
# middle of the screen and the cursor on it, and marks it there
# (copy-mode-mark-style, tmux.conf): jump-to-mark (M-x) comes back to it.
#
# A folded pane of a stack (stack.sh) is listed under its stack's window, and
# Enter opens it in the stack first, as Ctrl+Tab does (@stack_go). The
# headers, which only list the stack's titles, are left out.
#
#   search-panes.sh                          the picker
#   search-panes.sh list                     its rows, tab-separated: pane,
#                                            line, row, rows, window, text
#   search-panes.sh preview <pane> <row> <rows>
#   search-panes.sh jump <pane> [<line>]     no line: the pane itself
#
# A pane's lines and screen rows are both counted from 0 at the top of its
# history: <line> is the line's place among the lines, <row> its first screen
# row, and <rows> how many rows it takes. The preview goes by rows, which
# stay as they are while the popup is open. The jump goes by the line: a pane
# that changes size as the client comes to it has its lines wrapped again, at
# other rows, but in the same order.

tab=$(printf '\t')
# Lines of the pane that the preview shows above and below the line; its
# window opens centred on the line (+<context + 1>-/2).
context=100

list() {
  current=$(tmux display -p '#{pane_id}')
  # Each pane but the headers, after the window it shows in, padded to the
  # widest, and sorted: the current pane, then by window activity.
  tmux list-panes -a -F "#{pane_id}$tab#{session_name}$tab#{session_name}:#{window_index} #{=/20/…:#{?@wlabel,#{@wlabel},#{window_name}}}$tab#{window_activity}$tab#{@stack_head}$tab#{@stack_members}" |
    awk -F "$tab" -v current="$current" '
      {
        id[NR] = $1
        session[$1] = $2; window[$1] = $3; activity[$1] = $4; head[$1] = $5; header[$1] = $6
      }
      END {
        for (i = 1; i <= NR; i++) {
          p = id[i]
          if (header[p] != "") continue
          w = session[p] == "stacks" ? head[p] : p
          if (!(w in window)) continue
          shown[++n] = p
          of[p] = w
          if (length(window[w]) > width) width = length(window[w])
        }
        for (i = 1; i <= n; i++) {
          p = shown[i]
          printf "%s\t%s\t%-" width "s\n", p == current ? 9999999999 : activity[of[p]], p, window[of[p]]
        }
      }' |
    sort -t "$tab" -k1,1nr |
    while IFS="$tab" read -r _ pane window; do
      tmux capture-pane -p -F -N -T -S - -E - -t "$pane" </dev/null 2>/dev/null |
        awk -v pane="$pane" -v window="$window" '
          # A row starts with its flags, then a space.
          {
            flags = $0
            sub(/ .*/, "", flags)
            text = substr($0, length(flags) + 2)
            if (!open) {
              first[++n] = NR - 1
              line[n] = ""
            }
            line[n] = line[n] text
            open = flags ~ /W/
            rows[n] = NR - first[n]
          }
          END {
            for (i = n; i >= 1; i--) {
              t = line[i]
              sub(/[ \t]+$/, "", t)
              if (t !~ /[^ \t]/ || t in seen) continue
              seen[t] = 1
              printf "%s\t%d\t%d\t%d\t\033[38;2;83;94;115m%s\033[0m\t%s\n", pane, i - 1, first[i], rows[i], window, t
            }
          }'
    done
}

# capture-pane counts lines from the top of the screen, the history's
# negative: row <r> from the top of the history is line <r - history_size>.
# The line's own rows come again without their colours, to highlight.
preview() {
  pane=$1 row=$2 rows=$3
  hsize=$(tmux display -p -t "$pane" '#{history_size}' 2>/dev/null) || return 0
  from=$((row - context))
  [ "$from" -lt 0 ] && from=0
  last=$((row + rows - 1))
  tmux capture-pane -ep -S $((from - hsize)) -E $((last + context - hsize)) -t "$pane" \; \
    capture-pane -p -S $((row - hsize)) -E $((last - hsize)) -t "$pane" 2>/dev/null |
    awk -v pad=$((context - row + from)) -v at=$((row - from + 1)) -v rows="$rows" -v width="${FZF_PREVIEW_COLUMNS:-80}" '
      { l[NR] = $0 }
      END {
        n = NR - rows
        for (i = 0; i < pad; i++) print ""
        for (i = 1; i <= n; i++) {
          if (i < at || i >= at + rows) {
            print l[i] "\033[0m"
            continue
          }
          t = l[n + 1 + i - at]
          while (length(t) < width) t = t " "
          print "\033[38;2;255;255;255;48;2;20;41;38m" t "\033[0m"
        }
      }'
}

jump() {
  pane=$1 line=$2
  # A folded pane, waiting in the stacks session, opens in its stack first:
  # @stack_go, in its header's window, swaps it in for the open pane.
  head=$(tmux display -p -t "$pane" '#{?#{==:#{session_name},stacks},#{@stack_head},}' 2>/dev/null) || return 0
  if [ -n "$head" ]; then
    tmux set -w -t "$head" @stack_to "$pane" \; run-shell -C -t "$head" '#{E:@stack_go}'
  fi
  # -Z: a zoomed window stays zoomed, on the pane.
  tmux switch-client -Z -t "$pane" || return 0
  # No line: the pane itself (the pane search, when its title, names or
  # place matched).
  [ -n "$line" ] || return 0
  # The line's first row as the pane is now, at the client's size.
  row=$(tmux capture-pane -p -F -S - -E - -t "$pane" | awk -v line="$line" '
    !open && n++ == line { print NR - 1; exit }
    { flags = $0; sub(/ .*/, "", flags); open = flags ~ /W/ }')
  [ -n "$row" ] || return 0
  # The view starts at the row <top> that puts the line in the middle of the
  # screen, as near as the history's ends allow, and goto-line takes how far
  # that is from the bottom. The cursor goes from the top down to the line.
  read -r hsize height <<EOF
$(tmux display -p -t "$pane" '#{history_size} #{pane_height}')
EOF
  top=$((row - (height - 1) / 2))
  [ "$top" -gt "$hsize" ] && top=$hsize
  [ "$top" -lt 0 ] && top=0
  down=$((row - top))
  [ "$down" -ge "$height" ] && down=$((height - 1))
  set -- copy-mode -t "$pane" \; send -X -t "$pane" goto-line $((hsize - top)) \; send -X -t "$pane" top-line
  if [ "$down" -gt 0 ]; then
    set -- "$@" \; send -X -t "$pane" -N "$down" cursor-down
  fi
  tmux "$@" \; send -X -t "$pane" set-mark
}

pick() {
  # The preview's $SEARCH_PANES expands in the shell fzf runs it in.
  # shellcheck disable=SC2016
  picked=$(list | SEARCH_PANES=$0 fzf \
    --ansi \
    --delimiter="$tab" \
    --with-nth=5.. \
    --nth=2.. \
    --accept-nth=1,2 \
    --tiebreak=index \
    --reverse \
    --cycle \
    --no-separator \
    --prompt='  ' \
    --info=inline:'' \
    --preview='sh "$SEARCH_PANES" preview {1} {3} {4}' \
    --preview-window="down,60%,border-top,+$((context + 1))-/2")
  [ -n "$picked" ] || return 0
  jump "${picked%%"$tab"*}" "${picked#*"$tab"}"
}

case $1 in
  list) list ;;
  preview) preview "$2" "$3" "$4" ;;
  jump) jump "$2" "$3" ;;
  *) pick ;;
esac
