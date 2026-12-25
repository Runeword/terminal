# shellcheck shell=bash disable=SC2016
# A template: Nix fills in each @…@ with a store path from this topic's row
# in ../default.nix before the check runs this file.
# SC2016 is off: the single-quoted code is for the zsh under test to expand.
#
# tmux.sh: which tmux a shell outside tmux runs, the flake's or the
# terminal's own.

# A stand-in nix, first on the PATH: it logs its arguments to
# $HOME/stub/built and prints $HOME/stub/package, or fails while
# $HOME/stub/fail is there. The tmux of that package, the flake's, is the
# real one, but a server it starts has STARTED_BY=flake in its environment,
# which a server of the terminal's own (@tmux@, on the PATH) lacks.
mkdir -p "$HOME/stub/bin" "$HOME/stub/package/bin"
cat >"$HOME/stub/bin/nix" <<'EOF'
#!/bin/sh
echo "$*" >>"$HOME/stub/built"
if [ -e "$HOME/stub/fail" ]; then
  echo "error: no such commit" >&2
  exit 1
fi
echo "$HOME/stub/package"
EOF
cat >"$HOME/stub/package/bin/tmux" <<'EOF'
#!/bin/sh
STARTED_BY=flake exec @tmux@/bin/tmux "$@"
EOF
chmod +x "$HOME/stub/bin/nix" "$HOME/stub/package/bin/tmux"
export terminal_path="$HOME/stub/bin:@tmux@/bin:$PATH"
# typed SCRIPT [NAME=VALUE...]: runs SCRIPT in a zsh outside tmux that has
# tmux.sh's functions.
typed() {
  local script=$1
  shift
  env -u TMUX PATH="$terminal_path" "$@" @zsh@/bin/zsh -f -c ". @zsh@/.config/shell/functions/tmux.sh
    $script"
}
# fresh: no server, in a socket directory of its own, since a server just
# killed can still be on its socket, and nix not asked yet.
fresh() {
  TMUX_TMPDIR=$(mktemp -d) && export TMUX_TMPDIR
  : >"$HOME/stub/built"
}
# left: the sessions of the server that runs, which it ends, and whose tmux
# started it, or none, then how often nix was asked.
left() {
  local sessions by=terminal
  if sessions=$(@tmux@/bin/tmux list-sessions -F '#S' 2>/dev/null | paste -sd, -); then
    @tmux@/bin/tmux show-environment -g STARTED_BY >/dev/null 2>&1 && by=flake
    @tmux@/bin/tmux kill-server
    sessions="$sessions by $by"
  fi
  printf '%s, nix asked %s' "${sessions:-none}" "$(wc -l <"$HOME/stub/built")"
}

# The flake: GitHub's without a checkout in ~/terminal, that checkout's main
# branch with one, and what TMUX_FLAKE names over both. A checkout at a path
# a flake URL can't take is passed over. These have homes of their own, so
# that the tests below keep GitHub's.
mkdir -p "$HOME/checkout/terminal/.git" "$HOME/odd home/terminal/.git"
flakes=$(
  for home in "$HOME" "$HOME/checkout" "$HOME/odd home"; do
    typed '__tmux_flake; echo' HOME="$home"
  done
  typed '__tmux_flake; echo' HOME="$HOME/checkout" TMUX_FLAKE=/src/terminal
) || true
if [ "$flakes" = "github:Runeword/terminal
git+file://$HOME/checkout/terminal?ref=refs/heads/main
github:Runeword/terminal
/src/terminal" ]; then
  ok "a new server's flake is your checkout's main branch, else GitHub's, and TMUX_FLAKE wins over both"
else
  fail "the flakes picked without a checkout, with one, with one at a path with a space, and with TMUX_FLAKE over one are '$flakes'"
fi

# With no server, the first session starts the flake's tmux, its arguments as
# typed, and the next one joins it without asking nix.
fresh
typed 'tmux new-session -d -s "a b" "sleep 60"; tmux new -d -s c "sleep 60"' || true
asked=$(cat "$HOME/stub/built")
first=$(left)
if [ "$first" = "a b,c by flake, nix asked 1" ] &&
  [ "$asked" = "build --no-link --print-out-paths github:Runeword/terminal#tmux" ]; then
  ok "the first session starts the flake's tmux, its arguments as typed, and the next one joins it without nix"
else
  fail "two new sessions with no server left '$first', with nix asked '$asked'"
fi

# What starts no server doesn't ask nix, nor does a session that joins a
# server of the terminal's own.
fresh
typed 'tmux list-sessions; tmux -V' >/dev/null 2>&1 || true
none=$(left)
fresh
@tmux@/bin/tmux new-session -d -s old 'sleep 60'
typed 'tmux new -d -s new "sleep 60"' || true
joined=$(left)
if [ "$none" = "none, nix asked 0" ] && [ "$joined" = "new,old by terminal, nix asked 0" ]; then
  ok "a command that starts no server, and a session that joins one, run the terminal's own tmux without nix"
else
  fail "list-sessions and -V with no server left '$none', and a session that joins the terminal's own server '$joined'"
fi

# When nix can't build the flake's, the terminal's own starts, and says so.
fresh
touch "$HOME/stub/fail"
said=$(typed 'tmux new -d -s own "sleep 60"' 2>&1) || true
rm "$HOME/stub/fail"
own=$(left)
case "$own; $said" in
  "own by terminal, nix asked 1; "*"no such commit"*"nix could not build github:Runeword/terminal#tmux, so the terminal's own starts"*)
    ok "the terminal's own tmux starts, and says so, when nix can't build the flake's"
    ;;
  *) fail "a session with no server and nix failing left '$own' and said '$said'" ;;
esac

# Alt+T (__tmux_attach_session) with no server attaches to session 1 of the
# flake's tmux. The client needs a terminal, a pane of a config-less server.
fresh
@tmux@/bin/tmux -L outer -f /dev/null new-session -d -x 80 -y 24 \
  'env -u TMUX PATH="$terminal_path" @zsh@/bin/zsh -f -c ". @zsh@/.config/shell/functions/tmux.sh; __tmux_attach_session"'
for _ in $(seq 100); do
  attached=$(@tmux@/bin/tmux list-clients -F '#S' 2>/dev/null) && [ -n "$attached" ] && break
  sleep 0.1
done
@tmux@/bin/tmux -L outer kill-server || true
alt_t=$(left)
if [ "$attached" = 1 ] && [ "$alt_t" = "1 by flake, nix asked 1" ]; then
  ok "Alt+T with no server attaches to a first session of the flake's tmux"
else
  fail "Alt+T with no server attached a client to session '$attached' and left '$alt_t'"
fi

# In a pane, tmux is the server's, by its full path, which claude.bash takes.
found=$(typed 'command -v tmux; TMUX=/tmp/tmux-test,1,0 zsh -f -c ". @zsh@/.config/shell/functions/tmux.sh; command -v tmux"' \
  PATH="@zsh@/bin:$terminal_path" | paste -sd' ' -) || true
if [ "$found" = "tmux @tmux@/bin/tmux" ]; then
  ok "tmux is a function outside tmux, and the one on the PATH in a pane"
else
  fail "tmux outside tmux, then in a pane, is '$found'"
fi
