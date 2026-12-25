#!/bin/bash

# The flake a new tmux server runs from, this repo's, so that a commit here
# reaches the next server without building the terminal again. Picked as
# __claude_flake (claude.bash) picks claude's: what TMUX_FLAKE names, such as a
# commit (github:Runeword/terminal/<rev>) or another checkout; else your
# checkout in ~/terminal where there is one, as its main branch has it, pushed
# or not, while what is uncommitted doesn't run; else GitHub's main branch,
# which Nix looks for a newer commit of at most once an hour. A checkout at a
# path a flake URL can't take as it is (an absolute path of letters, digits and
# ._/- only) is passed over.
__tmux_flake() {
  local dir=$HOME/terminal
  if [ -n "${TMUX_FLAKE:-}" ]; then
    printf '%s' "$TMUX_FLAKE"
    return
  fi
  case "$dir" in
    [!/]* | *[!A-Za-z0-9._/-]*) ;;
    *)
      if [ -e "$dir/.git" ]; then
        printf '%s' "git+file://$dir?ref=refs/heads/main"
        return
      fi
      ;;
  esac
  printf '%s' github:Runeword/terminal
}

# tmux outside tmux, typed or called by the functions below. With no server
# running, a command that starts one (tmux alone, new, new-session) runs
# __tmux_flake's tmux, which the server keeps until it ends: Nix finds it in
# 50 ms while main stays put, and builds what changed when it moved. All else,
# an option before the command (-L) included, and everything once a server
# runs, is the tmux on the PATH, the terminal's own, so attaching never waits
# for Nix. The terminal's own starts too, rather than none, when Nix can't
# build the flake's: offline before a first fetch, or a commit that fails. A
# pane has no such function: its tmux is the server's, and claude.bash takes
# its full path (command -v).
if [ -z "${TMUX:-}" ]; then
  tmux() {
    local flake out
    case "${1:-new}" in
      new | new-session)
        if ! command tmux list-sessions >/dev/null 2>&1; then
          flake=$(__tmux_flake)
          if out=$(nix build --no-link --print-out-paths "$flake#tmux"); then
            "$out/bin/tmux" "$@"
            return
          fi
          echo "tmux: nix could not build $flake#tmux, so the terminal's own starts" >&2
        fi
        ;;
    esac
    command tmux "$@"
  }
fi

# The sessions but stacks, where the folded panes of a stack wait (tmux's
# stacked panes): no session key lists it, goes to it, or moves a window into
# it. Takes list-sessions' own arguments. tmux runs its own session steps
# (tmux-boost sessions and windows); these are zsh's, which runs them outside
# tmux too (Alt+T).
__tmux_sessions() { tmux list-sessions -f '#{!=:#{session_name},stacks}' "$@"; }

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
