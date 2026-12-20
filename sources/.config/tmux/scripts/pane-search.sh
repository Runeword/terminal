#!/bin/sh
# Alt+? (tools/search.conf) runs this in a popup: the panes, best first for the words
# typed, as tmux-pane-search ranks them (packages/tmux-pane-search) by their
# titles, folders, branches and AI names and what they printed lately, by the
# words and by what they mean. fzf only shows the rows (--disabled): every
# keystroke asks again (reload-sync, so that Enter never takes the rows of a
# query typed before), and the daemon that answers, started by the first
# query, keeps every pane in memory. The preview shows the lines that
# matched. Enter goes to the pane, onto the line that matched, in copy mode,
# as Alt+/ does (search-panes.sh jump), or to the pane itself when its title,
# names or place did; and logs the pick, so that the same words find the pane
# first next time. The pane the popup opens over is left out (as
# $TMUX_PANE_SEARCH_FROM, which every query and the pick read): there is
# nowhere to go in it, and it is the pane most likely to hold the words
# typed, in a question to its Claude about the pane looked for, which came
# first on them.

dir=${0%/*}
tab=$(printf '\t')
# The client's pane, as Alt+/ finds it (search-panes.sh list); empty, none is
# left out.
TMUX_PANE_SEARCH_FROM=$(tmux display -p '#{pane_id}' 2>/dev/null)
export TMUX_PANE_SEARCH_FROM

# The query is passed after --, so that one starting with - is no flag.
# shellcheck disable=SC2016
picked=$(tmux-pane-search query -- '' | fzf \
  --ansi \
  --disabled \
  --print-query \
  --delimiter="$tab" \
  --with-nth=3.. \
  --accept-nth=1,2 \
  --bind='change:reload-sync(tmux-pane-search query -- {q})' \
  --preview='tmux-pane-search preview {1} {2}' \
  --preview-window='down,60%,border-top' \
  --reverse \
  --cycle \
  --no-separator \
  --prompt='  ' \
  --info=inline:'') || exit 0

query=$(printf '%s\n' "$picked" | sed -n 1p)
sel=$(printf '%s\n' "$picked" | sed -n 2p)
pane=${sel%%"$tab"*}
[ -n "$pane" ] || exit 0
line=$(tmux-pane-search locate "$pane" "${sel#*"$tab"}")
tmux-pane-search pick "$pane" "$query" >/dev/null
exec sh "$dir/search-panes.sh" jump "$pane" "$line"
