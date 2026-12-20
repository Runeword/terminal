#!/bin/sh
# The window picker (tools/windows.conf, @windows-pick), in a popup: every
# window of every session but stacks (tools/stacks.conf), in fzf, the client's
# under the cursor. The client goes to each window the cursor goes to, in
# another session too, and stays where Enter or Escape leaves it.
#   pick
# It was tmux.sh's __tmux_switch_window, which the tmux server ran from the
# shell's tree. tmux runs it inside itself only.

pick() {
  current=$(tmux display-message -p '#{window_id}')
  at=$(tmux list-windows -a -f '#{!=:#{session_name},stacks}' -F '#{window_id}' | awk -v id="$current" '$1 == id { print NR }')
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
    --no-separator \
    --info=inline:'' \
    --bind='tab:down,btab:up' \
    --bind='focus:execute-silent(tmux switch-client -t {-1}; tmux select-window -t {-2})' \
    --bind="load:pos($at)" \
    >/dev/null
}

case ${1:-} in
  pick) pick ;;
  *)
    echo 'usage: windows.sh pick' >&2
    exit 2
    ;;
esac
