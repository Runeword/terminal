#!/bin/sh
# The steps of the numbered sessions (tools/sessions.conf) that tmux alone
# doesn't take:
#   renumber [<closed>]  close the gaps in the session numbers: the
#                        session-closed hook runs it with the closed
#                        session's name, @sessions-renumber without, as
#                        claude.bash does once it has restored Claude's
#                        sessions
#   new                  open a session numbered after the last and go to it,
#                        as M-n does from a session 0 or past a gap that
#                        tmux alone can't fill (@sessions-new)
#   pick                 pick a session in fzf, in a popup (@sessions-pick)
# They were tmux.sh's __tmux_renumber_sessions, __tmux_new_session and
# __tmux_switch_session, which the tmux server ran from the shell's tree. tmux
# runs these inside itself only: tmux.sh keeps what zsh runs outside tmux
# (Alt+T).

# The sessions but stacks, where the folded panes of a stack wait
# (tools/stacks.conf): no session key lists it, goes to it, or moves a window
# into it. Takes list-sessions' own arguments.
sessions() { tmux list-sessions -f '#{!=:#{session_name},stacks}' "$@"; }

# A session numbered after the last, which the client goes to.
new() {
  last=$(tmux list-sessions -F '#{session_name}' 2>/dev/null | grep -E '^[0-9]+$' | sort -n | tail -1)
  session=$(tmux new-session -d -s "$((${last:-0} + 1))" -P -F '#{session_name}')
  tmux switch-client -t "$session"
}

# The client goes to each session the cursor goes to, and stays on the one
# Enter picks.
pick() {
  current=$(tmux display-message -p '#{session_id}')
  at=$(sessions -F '#{session_id}' | awk -v id="$current" '$1 == id { print NR }')
  session=$(
    sessions -F '#{session_name}' 2>/dev/null | fzf \
      --reverse \
      --cycle \
      --height 50% \
      --no-separator \
      --prompt='  ' \
      --info=inline:'' \
      --bind='tab:down,btab:up' \
      --bind='enter:execute(echo {1})+abort' \
      --bind='focus:execute-silent(tmux switch-client -t {1})' \
      --bind="load:pos($at)"
  )
  [ -n "$session" ] || return 1
  tmux switch-client -t "$session"
}

# Compact numerically-named sessions back to a gap-free 1..N -- the session-level
# analogue of renumber-windows. Wired to the session-closed hook
# (tools/sessions.conf), so killing a middle session (2 of 1,2,3) closes the gap
# (-> 1,2) instead of leaving 1,3, and an attached session simply follows its own
# rename. Non-numeric session names are left untouched. Renaming the k-th smallest
# name to k is collision-free in this order: first the names that go down,
# ascending (the k-th smallest is then >= k, so its target slot is free), then
# those that go up, descending. Only a session 0 goes up, with those after it up to
# the gap: plain `tmux` names its first session 0, and 0 1 3 becomes 1 2 3.
#
# $1 is the closed session's name. tmux has moved its clients to the session
# before it by name as text (detach-on-destroy previous), which from ten sessions
# on is not the one before it in the status bar: closing 2 sends them to 10. So a
# client tmux moved goes on to the session before it by number, or from the first
# to the last. tmux moved it if it is on the session tmux picked and has no last
# session (tmux clears it). A client moved by C-M-Enter or M-S-<n> can look the
# same, when the session it left closed; those keys (@session_carry,
# tools/sessions.conf) name the session they close in @session_moved, which this
# leaves alone. With two such clients, one tmux moved can't be told from one
# already there, so neither moves.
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
renumber() {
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

case ${1:-} in
  renumber)
    shift
    renumber "${1:-}"
    ;;
  new) new ;;
  pick) pick ;;
  *)
    echo 'usage: sessions.sh renumber [<closed session>] | new | pick' >&2
    exit 2
    ;;
esac
