#!/bin/bash

# The sessions but stacks, where the folded panes of a stack wait (tmux.conf,
# Stacked panes): no session key lists it, goes to it, or moves a window into
# it. Takes list-sessions' own arguments.
__tmux_sessions() { tmux list-sessions -f '#{!=:#{session_name},stacks}' "$@"; }

__tmux_switch_session() {
  if [ "$(__tmux_sessions 2>/dev/null)" = "" ]; then
    trap 'return' INT
    printf 'new session name : ' && read -r input

    # An empty name would let tmux fall back to naming the session after its id,
    # which starts at 0; __tmux_new_session numbers from 1 like base-index does.
    if [ "$input" = "" ]; then
      __tmux_new_session
    else
      tmux new-session -s "$input"
    fi

    return 1
  fi

  local session_id
  session_id=$(tmux display-message -p '#{session_id}')

  local item_pos
  item_pos=$(__tmux_sessions -F '#{session_id}' | awk '{if ($1 == "'"$session_id"'") print NR}')

  local session
  session=$(
    __tmux_sessions -F "#{session_name}" 2>/dev/null | fzf \
      --reverse \
      --cycle \
      --height 50% \
      --no-separator \
      --prompt='  ' \
      --reverse \
      --info=inline:'' \
      --bind='tab:down,btab:up' \
      --bind='enter:execute(echo {1})+abort' \
      "${TMUX:+--bind="focus:execute-silent(tmux switch-client -t {1})"}" \
      "${TMUX:+--bind="load:pos($item_pos)"}"
  )

  [ "$session" = "" ] && return 1

  if [ "$TMUX" != "" ]; then
    tmux switch-client -t "$session"
  else
    tmux attach-session -t "$session"
  fi
}

__tmux_switch_window() {
  local item_pos
  local window_id

  window_id=$(tmux display-message -p '#{window_id}')
  item_pos=$(tmux list-windows -a -f '#{!=:#{session_name},stacks}' -F '#{window_id}' | awk '{if ($1 == "'"$window_id"'") print NR}')

  # A row is "<session><window> <window id> <session id>": three fields, read
  # from the end ({-1}, {-2}) because a window name can hold spaces. The list
  # shows all but the last two, the ids.
  tmux list-windows -a -f '#{!=:#{session_name},stacks}' -F '#{session_name}#{window_name} #{window_id} #{session_id}' 2>/dev/null | fzf \
    --with-nth='..-3' \
    --reverse \
    --cycle \
    --height 50% \
    --delimiter=' ' \
    --prompt='  ' \
    --reverse \
    --no-separator \
    --info=inline:'' \
    --bind='tab:down,btab:up' \
    "${TMUX:+--bind="focus:execute-silent(tmux switch-client -t {-1}; tmux select-window -t {-2})"}" \
    "${TMUX:+--bind="load:pos($item_pos)"}" \
    >/dev/null
}

__tmux_swap_or_create_window() {
  local target_index="$1"
  local current_index
  current_index=$(tmux display-message -p '#{window_index}')

  if [ "$current_index" = "$target_index" ]; then
    local last_index
    last_index=$(tmux display-message -t '{last}' -p '#{window_index}' 2>/dev/null)
    [ "$last_index" = "" ] && return 0
    tmux swap-window -t "$last_index" \; select-window -t "$last_index"
  elif tmux list-windows -F '#{window_index}' | grep -qx "$target_index"; then
    tmux swap-window -t "$target_index" \; select-window -t "$target_index"
  else
    # No window has that index: move this one right after the last window, as
    # C-<n> selects the last window then. renumber-windows closes the gap.
    tmux move-window -a -t '{end}'
  fi

  __tmux_flash_current_window
}

__tmux_new_session() {
  local max_session session_name
  max_session=$(tmux list-sessions -F '#{session_name}' 2>/dev/null | grep -E '^[0-9]+$' | sort -n | tail -1)
  session_name=$((${max_session:-0} + 1))

  session=$(tmux new-session -d -s"$session_name" -P -F "#{session_name}")

  if [ "$TMUX" != "" ]; then
    tmux switch-client -t "$session"
  else
    tmux attach-session -t "$session"
  fi
}

# Compact numerically-named sessions back to a gap-free 1..N -- the session-level
# analogue of renumber-windows. Wired to the session-closed hook in tmux.conf, so
# killing a middle session (2 of 1,2,3) closes the gap (-> 1,2) instead of leaving
# 1,3, and an attached session simply follows its own rename. Non-numeric session
# names are left untouched. Renaming the k-th smallest name to k is collision-free
# in this order: first the names that go down, ascending (the k-th smallest is
# then >= k, so its target slot is free), then those that go up, descending. Only
# a session 0 goes up, with those after it up to the gap: plain `tmux` names its
# first session 0, and 0 1 3 becomes 1 2 3.
#
# $1 is the closed session's name. tmux has moved its clients to the session
# before it by name as text (detach-on-destroy previous), which from ten sessions
# on is not the one before it in the status bar: closing 2 sends them to 10. So a
# client tmux moved goes on to the session before it by number, or from the first
# to the last. tmux moved it if it is on the session tmux picked and has no last
# session (tmux clears it). A client moved by C-M-Enter or M-S-<n> can look the
# same, when the session it left closed; those keys (tmux.conf, @session_carry)
# name the session they close in @session_moved, which this leaves alone. With
# two such clients, one tmux moved can't be told from one already there, so
# neither moves.
#
# It also refreshes every client's status line: tmux only flags a redraw for
# clients attached to the session that changed, but status-left lists all sessions
# (#{S:...}) on every bar, so a client on another session would otherwise show the
# killed/renamed sessions until the next status-interval tick (windows never lag).
#
# This runs on every session close and its latency is visible, so it is kept to
# two tmux round-trips and a single awk pass: one call reads the sessions, the
# clients and @session_moved, awk emits the whole command batch (the client move,
# renames + a refresh per client), and one 'source-file -' applies it. That is ~2x
# faster than looping rename/refresh in the shell -- close to the fixed cost of the
# hook's own fork.
__tmux_renumber_sessions() {
  tmux list-sessions -F 'S #{session_id} #{session_name}' ';' \
    list-clients -F 'C #{client_name} #{session_id} #{client_last_session}' ';' \
    display-message -p 'M #{@session_moved}' 2>/dev/null |
    LC_ALL=C awk -v closed="$1" '
      $1 == "S" {
        name = substr($0, length($2) + 4); id[name] = $2; all[++na] = name
        if (name ~ /^[0-9]+$/) s[++ns] = name
      }
      $1 == "C" { c[++nc] = $2; on[nc] = $3; last[nc] = NF > 3 }
      $1 == "M" { moved = $2 }
      END {
        for (i = 2; i <= ns; i++) {   # numeric insertion sort (ns is tiny)
          v = s[i]; j = i - 1
          while (j >= 1 && s[j] + 0 > v + 0) { s[j + 1] = s[j]; j-- }
          s[j + 1] = v
        }
        if (closed ~ /^[0-9]+$/ && closed != moved && ns) {
          for (i = 1; i <= na; i++) {   # tmux: the name before it as text, or the last
            if (all[i] "" < closed "" && (pt == "" || all[i] "" > pt "")) pt = all[i]
            if (top == "" || all[i] "" > top "") top = all[i]
          }
          if (pt == "") pt = top
          pn = s[ns]                    # the bar: the number before it, or the last
          for (i = ns; i >= 1; i--)
            if (s[i] + 0 < closed + 0) { pn = s[i]; break }
          if (pt ~ /^[0-9]+$/ && pt != pn) {
            for (i = 1; i <= nc; i++)
              if (on[i] == id[pt] && !last[i]) { n++; who = c[i] }
            if (n == 1) printf "switch-client -c \047%s\047 -t \047%s\047\n", who, id[pn]
          }
        }
        for (i = 1; i <= ns; i++)     # down, ascending: k-th smallest -> k
          if (s[i] + 0 > i) printf "rename-session -t =%s %d\n", s[i], i
        for (i = ns; i >= 1; i--)     # up (after a 0), descending
          if (s[i] + 0 < i) printf "rename-session -t =%s %d\n", s[i], i
        if (moved != "") print "set -gu @session_moved"
        for (i = 1; i <= nc; i++)     # force each client status line to redraw now
          printf "refresh-client -S -t %s\n", c[i]
      }' |
    tmux source-file -
}

__tmux_attach_session() {
  local session current
  [ "$TMUX" != "" ] && current=$(tmux display-message -p '#S')

  session=$(__tmux_sessions -F '#{session_attached} #{session_activity} #{session_name}' 2>/dev/null |
    awk -v current="$current" '$3 != current' |
    sort -k1,1nr -k2,2nr |
    awk 'NR==1 {print $3}')

  [ "$session" = "" ] && session=$(__tmux_sessions -F '#{session_name}' 2>/dev/null | head -1)

  if [ "$session" != "" ]; then
    if [ "$TMUX" != "" ]; then
      tmux switch-client -t "=$session"
    else
      tmux attach -t "=$session"
    fi
  else
    __tmux_new_session
  fi
}

__tmux_open_url() {
  if ! command -v tmux >/dev/null 2>&1 || [ "$TMUX" = "" ]; then
    return 1
  fi

  local input
  input="$(tmux capture-pane -p -S -3000)"

  local urls
  urls="$(
    echo "$input" |
      grep -oP 'https?://[^\s<>"{}|\\^`\[\]]+' |
      awk '!seen[$0]++' |
      fzf --tac --multi --reverse --no-separator --keep-right --border none --cycle --height 70% --info=inline:'' --header-first --prompt='  ' --wrap-sign='' --scheme=path --bind='ctrl-a:select-all'
  )"

  if [ "$urls" != "" ]; then
    echo "$urls" | while IFS= read -r url; do
      setsid xdg-open "$url" >/dev/null 2>&1 || setsid open "$url" >/dev/null 2>&1 &
    done
  fi
}

__tmux_flash_current_window() {
  tmux set -g window-status-current-format "#[fg=#ffffff,bold]#I #W"
  sleep 0.25
  tmux set -g window-status-current-format "#[fg=#ffffff]#I #W"
}
