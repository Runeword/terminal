# shellcheck shell=bash disable=SC2016
# A template: Nix fills in each @…@ with a store path from this topic's row
# in ../default.nix before the check runs this file.
# SC2016 is off: the single-quoted code is for the zsh under test to expand.
#
# claude.bash: what each chord hands `nix run` of the claude flake (whose
# claude-launch prepares the profile and confines claude, and is tested in
# the claude repo), the window it opens, or the start chord's stacked pane,
# which stays open when the launch fails, or the pane chord's own shell, the
# reviews, the session tools, which run the flake's programs by store path,
# and ca.

# leader-aliases separates a row's fields with a no-break space.
sep=$(printf '\302\240')
# What a launch starts with: the stand-in nix below, by full path.
launch="$HOME/stub/bin/nix run github:Runeword/claude --"

# A stand-in nix, first on PATH where a test runs a launch or a picker.
# `nix run FLAKE -- ARGS` is the launch: it saves its argv and environment
# to $HOME/stub/out, which claude-launch would get, and fails with a
# refusal when an argument says fail. `nix build --no-link
# --print-out-paths FLAKE#PACKAGE` logs its arguments to $HOME/stub/built
# and prints $STUB_PACKAGE, a directory whose bin/ holds the stand-ins a
# test needs ($HOME/stub/package unless it says otherwise).
mkdir -p "$HOME/stub/bin" "$HOME/stub/package/bin"
cat >"$HOME/stub/bin/nix" <<'EOF'
#!/bin/sh
case $1 in
  run)
    mkdir -p "$HOME/stub/out"
    printf '%s\n' "$@" >"$HOME/stub/out/argv"
    env >"$HOME/stub/out/env"
    for a; do
      if [ "$a" = fail ]; then
        echo "claude: refused" >&2
        exit 3
      fi
    done
    ;;
  build)
    echo "$*" >>"$HOME/stub/built"
    echo "${STUB_PACKAGE:-$HOME/stub/package}"
    ;;
  *) exit 1 ;;
esac
EOF
# The flake's claude-plugins: two default plugins, and two MCP ones.
cat >"$HOME/stub/package/bin/claude-plugins" <<'EOF'
#!/bin/sh
case $1 in
  --default) printf 'nix-lsp\nmemory-gate\n' ;;
  --mcp) printf 'figma-mcp\ngoogle-workspace-mcp\n' ;;
  *) printf 'nix-lsp\nmemory-gate\nnix-mcp\nfigma-mcp\ngoogle-workspace-mcp\n' ;;
esac
EOF
chmod +x "$HOME/stub/bin/nix" "$HOME/stub/package/bin/claude-plugins"
# launched SCRIPT [NAME=VALUE...]: runs SCRIPT in zsh, outside tmux, so a
# launch is eval'd here, with the stand-in nix on PATH.
launched() {
  local script=$1
  shift
  rm -rf "$HOME/stub/out" "$HOME/stub/built"
  env -u TMUX PATH="$HOME/stub/bin:$PATH" "$@" @zsh@/bin/zsh -f -c "$script"
}
# built PACKAGE: the stand-in nix built PACKAGE of the claude flake.
built() {
  grep -qxF -- "build --no-link --print-out-paths github:Runeword/claude#$1" "$HOME/stub/built"
}
# handed NAME=VALUE...: the launch's environment had each.
handed() {
  local kv
  for kv; do
    grep -qxF -- "$kv" "$HOME/stub/out/env" || return 1
  done
}

# A plain launch (leader c) is nix run of the claude flake, GitHub's,
# handed the profile, ~/.claude-<n>, and claude's arguments as typed after
# --, and no plugin list, so claude-launch loads its default ones; the
# command names nix by full path, as a tmux pane, which has the tmux
# server's PATH, needs it. CLAUDE_FLAKE names another flake.
plain='. @zsh@/.config/shell/functions/claude.bash
  __claude_run() { printf "%s\n" "$__CLAUDE_CMD"; }
  __claude 2 --resume "a b"'
if [ "$(PATH=$HOME/stub/bin:$PATH @zsh@/bin/zsh -f -c "$plain")" = "CLAUDE_CONFIG_DIR=\$HOME/.claude-2 $launch --resume a\\ b " ]; then
  ok "a plain launch hands nix run of GitHub's claude flake, by full path, the profile and claude's arguments as typed, and leaves the plugins to its defaults"
else
  fail "a plain launch hands nix run: $(PATH=$HOME/stub/bin:$PATH @zsh@/bin/zsh -f -c "$plain")"
fi
case "$(CLAUDE_FLAKE=/src/claude PATH=$HOME/stub/bin:$PATH @zsh@/bin/zsh -f -c "$plain")" in
  "CLAUDE_CONFIG_DIR=\$HOME/.claude-2 $HOME/stub/bin/nix run /src/claude -- --resume a\\ b ") ok "CLAUDE_FLAKE names the flake a launch runs" ;;
  *) fail "a launch does not run the flake CLAUDE_FLAKE names" ;;
esac
# With a checkout in ~/claude, a launch runs its main branch, by a git+file
# URL whose ? the command quotes, and CLAUDE_FLAKE still wins over it. They
# have a home of their own, so that the other tests keep GitHub's flake.
checkout_home=$HOME/checkout stub_path=$HOME/stub/bin:$PATH
mkdir -p "$checkout_home/claude/.git"
checkout=$(HOME=$checkout_home PATH=$stub_path @zsh@/bin/zsh -f -c "$plain")
if [ "$checkout" = "CLAUDE_CONFIG_DIR=\$HOME/.claude-2 $HOME/stub/bin/nix run git+file://$checkout_home/claude\\?ref=refs/heads/main -- --resume a\\ b " ]; then
  ok "with a checkout in ~/claude, a launch runs its main branch"
else
  fail "with a checkout in ~/claude, a launch hands nix run: $checkout"
fi
case "$(HOME=$checkout_home CLAUDE_FLAKE=/src/claude PATH=$stub_path @zsh@/bin/zsh -f -c "$plain")" in
  "CLAUDE_CONFIG_DIR=\$HOME/.claude-2 $HOME/stub/bin/nix run /src/claude -- --resume a\\ b ") ok "CLAUDE_FLAKE wins over a checkout in ~/claude" ;;
  *) fail "with a checkout in ~/claude, a launch does not run the flake CLAUDE_FLAKE names" ;;
esac
missing='. @zsh@/.config/shell/functions/claude.bash
  __claude_run() { echo ran; }
  __claude'
case "$(@zsh@/bin/zsh -f -c "$missing" 2>&1)" in
  *ran*) fail "a launch ran without nix on PATH" ;;
  *"nix not found on PATH"*) ok "without nix on PATH, a launch says so and runs nothing" ;;
  *) fail "without nix on PATH, a launch does not say why it runs nothing" ;;
esac

# A launch runs in a pane, whose environment is the tmux server's, not this
# shell's: so the command carries a credential opt-in, the network filter's
# extra hosts, CLAUDE_SANDBOX=0 and a live config tree, as this shell has
# them.
carried='. @zsh@/.config/shell/functions/claude.bash
  CLAUDE_SANDBOX_ALLOW_GH=1 CLAUDE_SANDBOX_NET_ALLOW="a.example *.b.example" CLAUDE_SANDBOX=0 CLAUDE_SOURCES_ROOT=/live __claude'
launched "$carried"
if handed CLAUDE_SANDBOX_ALLOW_GH=1 "CLAUDE_SANDBOX_NET_ALLOW=a.example *.b.example" CLAUDE_SANDBOX=0 \
  CLAUDE_SOURCES_ROOT=/live "CLAUDE_CONFIG_DIR=$HOME/.claude-1" &&
  ! grep -q '^CLAUDE_PLUGINS=' "$HOME/stub/out/env"; then
  ok "a launch carries its credential, extra hosts, CLAUDE_SANDBOX=0 and live tree to claude-launch"
else
  fail "a launch does not carry what this shell set to claude-launch: $(grep '^CLAUDE_' "$HOME/stub/out/env" | tr '\n' ' ')"
fi
# The line itself the claude flake runs too: its claude-launcher check
# (launcher/test.sh, sent_env and sent_args) runs a copy of this very line,
# for a session in profile 7 with gh, jira, two extra hosts and two plugins,
# resuming "a b", through claude-launch, which stands where `nix run <flake>
# --` does here. A change to the line changes both copies.
sent='. @zsh@/.config/shell/functions/claude.bash
  __claude_run() { print -r -- "$__CLAUDE_CMD"; }
  sent() {
    local __CLAUDE_PLUGINS="nix-mcp memory-gate"
    CLAUDE_SANDBOX_ALLOW_GH=1 CLAUDE_SANDBOX_ALLOW_JIRA=1 CLAUDE_SANDBOX_NET_ALLOW="a.example *.b.example" __claude 7 --resume "a b"
  }
  sent'
line='CLAUDE_SANDBOX_ALLOW_GH=1 CLAUDE_SANDBOX_ALLOW_JIRA=1 CLAUDE_SANDBOX_NET_ALLOW=a.example\ \*.b.example CLAUDE_CONFIG_DIR=$HOME/.claude-7 CLAUDE_PLUGINS=nix-mcp\ memory-gate '"$launch"' --resume a\ b '
if [ "$(PATH=$HOME/stub/bin:$PATH @zsh@/bin/zsh -f -c "$sent")" = "$line" ]; then
  ok "a launch with gh, jira, extra hosts and two plugins is the line the claude flake's claude-launcher check runs"
else
  fail "a launch is no longer the line the claude flake's claude-launcher check runs: $(PATH=$HOME/stub/bin:$PATH @zsh@/bin/zsh -f -c "$sent")"
fi

# The connection picker (leader cc) launches a plain session plus what
# was picked: a credential as its opt-in, an MCP plugin on top of the
# default ones, which the flake's claude-plugins names. A stand-in fzf
# picks jira, figma-mcp and google-workspace-mcp.
connect='. @zsh@/.config/shell/functions/claude.bash
  fzf() { printf "jira\nfigma-mcp\ngoogle-workspace-mcp\n"; }
  __claude_connect'
launched "$connect"
if handed CLAUDE_SANDBOX_ALLOW_JIRA=1 \
  "CLAUDE_PLUGINS=nix-lsp memory-gate figma-mcp google-workspace-mcp" &&
  ! grep -q '^CLAUDE_SANDBOX_ALLOW_GH=1' "$HOME/stub/out/env" && built default; then
  ok "the connection picker launches jira, figma-mcp and google-workspace-mcp on top of the default plugins the flake's claude-plugins names"
else
  fail "the connection picker does not launch what was picked: $(grep '^CLAUDE_' "$HOME/stub/out/env" | tr '\n' ' ')"
fi
# The plugin picker (leader cpl) loads exactly what was picked.
picked='. @zsh@/.config/shell/functions/claude.bash
  fzf() { printf "nix-mcp\nmemory-gate\n"; }
  __claude_plugins'
launched "$picked"
if handed "CLAUDE_PLUGINS=nix-mcp memory-gate"; then
  ok "the plugin picker loads exactly the plugins picked"
else
  fail "the plugin picker does not load exactly what was picked"
fi

# The microVM chord (leader cv) launches the same session in claude-vm, with
# a profile of its own, ~/.claude-vm-N, since claude-vm refuses one holding a
# login; CLAUDE_SANDBOX=0 does not unwrap it, which claude-launch sees to. Its
# connection picker (leader cvc) carries gh, jira and firebase as well:
# claude-vm keeps their credentials on the host.
vm='. @zsh@/.config/shell/functions/claude.bash
  __claude_vm'
launched "$vm"
if handed CLAUDE_LAUNCH_VM=1 "CLAUDE_CONFIG_DIR=$HOME/.claude-vm-1"; then
  ok "the microVM chord launches in claude-vm, with a profile of its own"
else
  fail "the microVM chord does not launch in claude-vm with its own profile"
fi
vmconnect='. @zsh@/.config/shell/functions/claude.bash
  fzf() { printf "gh\njira\nfirebase\n"; }
  __claude_vm_connect'
launched "$vmconnect"
if handed CLAUDE_LAUNCH_VM=1 CLAUDE_SANDBOX_ALLOW_GH=1 CLAUDE_SANDBOX_ALLOW_JIRA=1 CLAUDE_SANDBOX_ALLOW_FIREBASE=1; then
  ok "the microVM connection picker launches gh, jira and firebase in claude-vm, their flags carried"
else
  fail "the microVM connection picker does not launch gh, jira and firebase in claude-vm"
fi

# A window whose launch fails stays open until a key is pressed, so its
# refusal can be read; one a launch ran in closes as any other. The window
# sets that on its own pane before the launch runs, so a detached window,
# as the restore makes, gets it too, and this shell's own pane stays as it
# is. A real tmux server, and the stand-in nix, whose launch fails when
# asked to. The windows are read once the launches are done, 10 s at most:
# read a second on, on a machine busy with a smoke run's builds, two were
# still running.
export TMUX_TMPDIR=$TMPDIR/tmux
mkdir -p "$TMUX_TMPDIR"
@tmux@/bin/tmux -L claude -f /dev/null new-session -d -s s -x 80 -y 24 'sleep 120'
socket=$(@tmux@/bin/tmux -L claude display-message -p '#{socket_path}')
windows='. @zsh@/.config/shell/functions/claude.bash
  __claude fail
  __claude
  __claude_sessions_reopen fail 1 "$HOME" - - - -'
TMUX="$socket,0,0" PATH="$HOME/stub/bin:@tmux@/bin:$PATH" @zsh@/bin/zsh -f -c "$windows" 2>"$TMPDIR/windows.err"
settled='0::off 1:3:failed-key 1:3:failed-key '
for _ in $(seq 100); do
  panes=$(@tmux@/bin/tmux -L claude list-panes -a -F '#{pane_dead}:#{pane_dead_status}:#{remain-on-exit}' | sort | tr '\n' ' ')
  [ "$panes" = "$settled" ] && break
  sleep 0.1
done
@tmux@/bin/tmux -L claude kill-server
if [ "$panes" = "$settled" ]; then
  ok "a window whose launch fails stays open for its refusal, detached or not, and one a launch ran in closes"
else
  fail "the windows the launches ran in are '$panes': $(cat "$TMPDIR/windows.err")"
fi

# The pane chord (leader ch) starts claude in the shell it was typed in,
# though that shell is in tmux: the launch runs there, as outside tmux, with
# claude's arguments, and opens no window.
@tmux@/bin/tmux -L claude -f /dev/null new-session -d -s s -x 80 -y 24 'sleep 120'
rm -rf "$HOME/stub/out"
here='. @zsh@/.config/shell/functions/claude.bash
  __claude_here --resume x'
TMUX="$socket,0,0" PATH="$HOME/stub/bin:@tmux@/bin:$PATH" @zsh@/bin/zsh -f -c "$here" 2>"$TMPDIR/here.err"
windows=$(@tmux@/bin/tmux -L claude list-windows -a | wc -l)
@tmux@/bin/tmux -L claude kill-server
if [ "$windows" -eq 1 ] && [ "$(tail -n 2 "$HOME/stub/out/argv" 2>/dev/null | paste -sd' ' -)" = "--resume x" ] &&
  handed "CLAUDE_CONFIG_DIR=$HOME/.claude-1"; then
  ok "the pane chord starts claude in the shell it was typed in, in tmux too, with its arguments, and opens no window"
else
  fail "the pane chord, in tmux, left $windows window(s) and handed the launch '$(paste -sd' ' - <"$HOME/stub/out/argv" 2>/dev/null)': $(cat "$TMPDIR/here.err")"
fi
if @leaderAliases@/bin/leader-aliases @zsh@/.config/leader-aliases/leader.conf |
  awk -F "$sep" '$1 ~ /^ch +$/ && $5 == "__claude_here" && $6 == "run" { found = 1 } END { exit !found }'; then
  ok "the bundled leader.conf runs __claude_here with ch"
else
  fail "the bundled leader.conf does not run __claude_here with ch"
fi
# The picker runs a chord without Enter only once the typed chord leaves one
# row, so a chord that starts another (cl and a clh) waits for Enter.
for chord in cl ch; do
  starts=$(@leaderAliases@/bin/leader-aliases @zsh@/.config/leader-aliases/leader.conf |
    awk -F "$sep" -v c="$chord" 'index($1, c) == 1 { sub(/ +$/, "", $1); print $1 }' | paste -sd' ' -)
  if [ "$starts" = "$chord" ]; then
    ok "no other chord in the bundled leader.conf starts with $chord, so $chord runs without Enter"
  else
    fail "the chords in the bundled leader.conf that start with $chord are '$starts', not $chord alone, so $chord does not run as soon as it is typed"
  fi
done

# The start chord (leader cl) opens its launch in a pane stacked under the
# shell's, in the shell's window, as M-h opens one: it hands the stack.sh of
# the tmux server's tree, which the PERMEANCE_TREE of the server's
# environment names, the below step, the shell's pane, the shell's
# directory, any # in it doubled for tmux's -c, and the line a pane of its
# own runs, which keeps that pane open when the launch fails; it opens no
# window. When that stack.sh opens no pane, or the server names no tree,
# the launch gets a window, as the other chords' do. A real tmux server,
# the stand-in nix, whose launch fails here so that its pane stays to be
# counted, and a stand-in stack.sh that records what it is handed and,
# unless told not to, opens the pane as a split of the shell's, which
# focuses it, as stack.sh focuses the pane it opens.
mkdir -p "$HOME/stack/tree/.config/tmux/scripts" "$HOME/proj#1"
cat >"$HOME/stack/tree/.config/tmux/scripts/stack.sh" <<'EOF'
printf '%s\n' "$@" >"$HOME/stack/handed"
[ -e "$HOME/stack/none" ] || tmux split-window -t "$2" -c "$3" "$4"
EOF
# stacked TREE: the start chord typed in the shell of the lone pane of a
# new tmux server whose environment names TREE (no tree when empty), in
# $HOME/proj#1. It sets stack_shell to that pane, and stack_panes to each
# pane's window, then whether it is dead, its status and remain-on-exit,
# read once the launch's pane is dead, 10 s at most.
stacked() {
  rm -rf "$HOME/stub/out" "$HOME/stack/handed" "$HOME/stack/line"
  @tmux@/bin/tmux -L claude -f /dev/null new-session -d -s s -x 80 -y 24 'sleep 120'
  if [ -n "$1" ]; then
    @tmux@/bin/tmux -L claude set-environment -g PERMEANCE_TREE "$1"
  else
    @tmux@/bin/tmux -L claude set-environment -gu PERMEANCE_TREE
  fi
  stack_shell=$(@tmux@/bin/tmux -L claude display-message -p -t s: '#{pane_id}')
  (cd "$HOME/proj#1" && TMUX="$socket,0,0" TMUX_PANE=$stack_shell PATH="$HOME/stub/bin:@tmux@/bin:$PATH" \
    @zsh@/bin/zsh -f -c '. @zsh@/.config/shell/functions/claude.bash
      __claude_stack fail
      print -r -- "$__CLAUDE_PANE_CMD" >"$HOME/stack/line"') 2>>"$TMPDIR/stack.err"
  for _ in $(seq 100); do
    stack_panes=$(@tmux@/bin/tmux -L claude list-panes -a -F '#{window_index}:#{pane_dead}:#{pane_dead_status}:#{remain-on-exit}' | sort | tr '\n' ' ')
    case $stack_panes in *:1:3:failed-key*) break ;; esac
    sleep 0.1
  done
  @tmux@/bin/tmux -L claude kill-server
}
stacked "$HOME/stack/tree"
stack_handed=$(printf '%s\n' below "$stack_shell" "$HOME/proj##1" "$(cat "$HOME/stack/line" 2>/dev/null)")
if [ "$stack_panes" = '0:0::off 0:1:3:failed-key ' ] && [ "$(cat "$HOME/stack/handed" 2>/dev/null)" = "$stack_handed" ] &&
  handed "CLAUDE_CONFIG_DIR=$HOME/.claude-1"; then
  ok "the start chord opens its launch in a pane stacked under the shell's, through the stack.sh of the tmux server's tree, in the shell's directory, any # doubled, and opens no window"
else
  fail "the start chord left the panes '$stack_panes' and handed stack.sh '$(tr '\n' '|' <"$HOME/stack/handed" 2>/dev/null)': $(cat "$TMPDIR/stack.err")"
fi
touch "$HOME/stack/none"
stacked "$HOME/stack/tree"
rm "$HOME/stack/none"
stack_none=$stack_panes stack_asked=$(head -n 1 "$HOME/stack/handed" 2>/dev/null)
stacked ""
if [ "$stack_none" = '0:0::off 1:1:3:failed-key ' ] && [ "$stack_asked" = below ] &&
  [ "$stack_panes" = '0:0::off 1:1:3:failed-key ' ] && [ ! -e "$HOME/stack/handed" ]; then
  ok "the start chord opens its launch in a window when the stack.sh of the tmux server's tree opens no pane, or the server names no tree"
else
  fail "the start chord left the panes '$stack_none' when stack.sh opened none (it was asked '$stack_asked'), and '$stack_panes' when the server named no tree: $(cat "$TMPDIR/stack.err")"
fi
if @leaderAliases@/bin/leader-aliases @zsh@/.config/leader-aliases/leader.conf |
  awk -F "$sep" '$1 ~ /^cl +$/ && $5 == "__claude_stack" && $6 == "run" { found = 1 } END { exit !found }'; then
  ok "the bundled leader.conf runs __claude_stack with cl"
else
  fail "the bundled leader.conf does not run __claude_stack with cl"
fi

# The review paid by the API credits (__claude_review) runs claude in
# this pane, since a tmux window would start without the key, hands it
# the key in its environment, and launches it with Read as its only
# tool and the repository's settings ignored. Stand-ins for git and pass
# give it a change to review and a key.
review='. @zsh@/.config/shell/functions/claude.bash
  git() { case $1 in rev-parse) [ "$2" = --show-toplevel ] && pwd || return 1 ;; diff) echo change ;; esac; }
  pass() { echo sk-test; }
  __claude_run() { printf "%s|%s|%s\n" "$TMUX" "$ANTHROPIC_API_KEY" "$__CLAUDE_CMD"; }
  __claude_review'
case "$(TMUX=x CLAUDE_SANDBOX=0 PATH=$HOME/stub/bin:@jq@/bin:$PATH @zsh@/bin/zsh -f -c "$review")" in
  "|sk-test|"*" -p --bare --tools Read --setting-sources user --strict-mcp-config --add-dir "*)
    ok "the review runs claude in this pane, with its key in the environment and Read as its only tool"
    ;;
  *) fail "the review does not run claude Read-only, in this pane, with its key in the environment" ;;
esac

# The review in the microVM (__claude_vm_review) hands /code-review its
# arguments and Bash, in this pane, through claude-vm with the Console
# key's pass entry, on a clone under the cache rather than the
# repository, and with the bundles rather than the live trees, the
# terminal's and claude's. A stand-in git makes the clone.
vmreview='. @zsh@/.config/shell/functions/claude.bash
  git() { case $1 in rev-parse) pwd ;; clone) mkdir -p "${@[-1]}" ;; esac; }
  __claude_run() { printf "%s|%s|%s|%s|%s|%s|%s\n" "$TMUX" "$CLAUDE_VM_CREDENTIAL_PASS" "${PERMEANCE_ROOT-unset}" "${CLAUDE_SOURCES_ROOT-unset}" "$PERMEANCE_TREE" "$PWD" "$__CLAUDE_CMD"; }
  export PERMEANCE_ROOT=/live CLAUDE_SOURCES_ROOT=/live-claude
  __claude_vm_review low src/'
case "$(TMUX=x XDG_CACHE_HOME=$HOME/cache PATH=$HOME/stub/bin:@jq@/bin:$PATH @zsh@/bin/zsh -f -c "$vmreview")" in
  "|claude/anthropic-api-key|unset|unset|/nix/store/"*"|$HOME/cache/claude-review."*"|CLAUDE_CONFIG_DIR=\$HOME/.claude-vm-1 CLAUDE_LAUNCH_VM=1 $launch -p --allowedTools Bash --no-session-persistence --max-budget-usd 5 /code-review\ low\ src/ ")
    ok "the microVM review runs /code-review with Bash on a clone, in this pane, with the Console key's entry and without the live tree"
    ;;
  *) fail "the microVM review does not run /code-review on a clone with the Console key's entry and without the live tree" ;;
esac

# The review in an OpenShell sandbox (__claude_openshell_review) hands
# openshell-nix's claude-review the claude command: the model and the effort
# its two pickers chose, then the arguments it was given, so a --model typed
# in the alias comes last and wins, and the request after --. A stand-in fzf
# picks claude-sonnet-5-5 from the models and high from the efforts, and a
# stand-in nix prints each argument in brackets, so the request shows as one.
osreview='. @zsh@/.config/shell/functions/claude.bash
  fzf() { while IFS= read -r l; do case $l in claude-sonnet-5-5|high) echo "$l" ;; esac; done; }
  nix() { printf "[%s]" "$@"; }
  __claude_openshell_review --model claude-opus-5-5 -- "-v look for bugs"'
case "$(@zsh@/bin/zsh -f -c "$osreview")" in
  "[run][--refresh][git+ssh://git@github.com/Runeword/openshell-nix#claude-review][--][env][CLAUDE_CODE_AMBER_ASTROLABE=1][claude][-p][--model][claude-sonnet-5-5][--effort][high][--max-budget-usd][20][--permission-mode][dontAsk][--tools][Read,Grep,Glob,Agent][--model][claude-opus-5-5][--][-v look for bugs]")
    ok "the OpenShell review hands claude-review the picked model and effort, then the alias's flags, then the request after --"
    ;;
  *) fail "the OpenShell review does not hand claude-review the picked model and effort, the alias's flags and the request after --" ;;
esac
# Escape in either picker starts no review: a stand-in fzf picks a model,
# then leaves the effort picker with escape's status, 130.
osescape='. @zsh@/.config/shell/functions/claude.bash
  fzf() { while IFS= read -r l; do [ "$l" = claude-opus-5-5 ] && { echo "$l"; return 0; }; done; return 130; }
  nix() { echo started; }
  __claude_openshell_review -- "look for bugs"'
if [ -z "$(@zsh@/bin/zsh -f -c "$osescape")" ]; then
  ok "escape in the OpenShell review's effort picker starts no review"
else
  fail "the OpenShell review starts after escape in its effort picker"
fi

# The openshell chords (leader co*, eval rows) put a nix run line on the
# prompt: from the checkout in ~/openshell-nix, at its main branch, where
# there is one, or else from GitHub; and nothing, with a message, when
# OPENSHELL_NIX names no checkout, so the chord runs nothing.
mkdir -p "$TMPDIR/oshome/openshell-nix/.git" "$TMPDIR/nohome"
oschord='. @zsh@/.config/shell/functions/claude.bash
  __claude_openshell claude-sandbox "-- --name <name> --upload ."'
case "$(HOME=$TMPDIR/oshome @zsh@/bin/zsh -f -c "$oschord")" in
  "nix run 'git+file://$TMPDIR/oshome/openshell-nix?ref=refs/heads/main#claude-sandbox' -- --name <name> --upload . ")
    ok "an openshell chord runs the checkout in ~/openshell-nix, at its main branch"
    ;;
  *) fail "an openshell chord does not run the checkout in ~/openshell-nix at its main branch" ;;
esac
case "$(HOME=$TMPDIR/nohome @zsh@/bin/zsh -f -c "$oschord")" in
  "nix run 'git+ssh://git@github.com/Runeword/openshell-nix#claude-sandbox' -- --name <name> --upload . ")
    ok "without a checkout in ~/openshell-nix, an openshell chord runs GitHub's"
    ;;
  *) fail "without a checkout in ~/openshell-nix, an openshell chord does not run GitHub's" ;;
esac
if osnone=$(HOME=$TMPDIR/oshome OPENSHELL_NIX=$TMPDIR/nowhere @zsh@/bin/zsh -f -c "$oschord" 2>&1); then
  fail "an openshell chord prints a line to run when OPENSHELL_NIX names no checkout"
else
  case "$osnone" in
    "claude: OPENSHELL_NIX is $TMPDIR/nowhere, which holds no git checkout")
      ok "an openshell chord prints nothing to run, and says why, when OPENSHELL_NIX names no checkout"
      ;;
    *) fail "an openshell chord does not say that OPENSHELL_NIX names no checkout: $osnone" ;;
  esac
fi

# The OpenShell session chord (leader cos, an eval row) prints the session's
# nix run line with --pick, with which openshell-nix's claude-session has fzf
# ask which of firebase, jira, gh and aws the session gets: the picker that
# was __claude_openshell_connect here. The row is read from the bundled
# leader.conf, as the chord runs it.
oscos=$(awk -F '\t' '$1 ~ /^cos *$/ { print $4 }' @zsh@/.config/leader-aliases/leader.conf)
case "$(HOME=$TMPDIR/oshome @zsh@/bin/zsh -f -c ". @zsh@/.config/shell/functions/claude.bash; $oscos")" in
  "nix run 'git+file://$TMPDIR/oshome/openshell-nix?ref=refs/heads/main#claude-session' -- --pick ")
    ok "the OpenShell session chord runs the checkout's claude-session with --pick, which asks for the connections"
    ;;
  *) fail "the OpenShell session chord does not run claude-session with --pick: $oscos" ;;
esac

# The session eraser (leader cx) hands every marked session to one
# `claude-sessions rm -ask`, the claude flake's, by store path, which asks
# about them all at once. A stand-in fzf, given --multi, marks every row
# and presses enter: it runs the become() bound to enter on their ids.
# The stand-in claude-sessions is in the package the stand-in nix builds,
# not on PATH.
mkdir -p "$HOME/sessions/bin"
printf '#!/bin/sh\nif [ "$1" = list ]; then printf "a\\tA\\nb\\tB\\n"; else echo "$*"; fi\n' \
  >"$HOME/sessions/bin/claude-sessions"
chmod +x "$HOME/sessions/bin/claude-sessions"
erase='. @zsh@/.config/shell/functions/claude.bash
  fzf() { for o; do case $o in --multi) m=1 ;; --bind=enter:become*) c=$o ;; esac; done
    [ "$m" ] || return 1; c=${c#*"become("}; c=${c%")"}; eval "${c/"{+1}"/$(cut -f1 | tr "\n" " ")}"; }
  __claude_sessions_rm'
rm -f "$HOME/stub/built"
if [ "$(STUB_PACKAGE=$HOME/sessions PATH=$HOME/stub/bin:$PATH @zsh@/bin/zsh -f -c "$erase")" = "rm -ask a b" ] && built claude-sessions; then
  ok "the session eraser hands the claude flake's claude-sessions rm every marked session at once"
else
  fail "the session eraser does not hand claude-sessions rm the marked sessions"
fi

# The fork picker (leader cf) resumes the picked session under a new
# session ID: a stand-in fzf picks session a.
fork='. @zsh@/.config/shell/functions/claude.bash
  fzf() { echo a; }
  __claude_run() { printf "%s\n" "$__CLAUDE_CMD"; }
  __claude_sessions_fork'
case "$(CLAUDE_SANDBOX=0 STUB_PACKAGE=$HOME/sessions PATH=$HOME/stub/bin:@jq@/bin:$PATH @zsh@/bin/zsh -f -c "$fork")" in
  *"$launch --resume a --fork-session ") ok "the fork picker resumes the picked session as a fork" ;;
  *) fail "the fork picker does not fork the picked session" ;;
esac

# The backup (leader css) is claude-sessions backup; its restore (leader
# csr) picks backups, and sessions of theirs, in one fzf that selects
# as ga's does, its binds and preview running claude-sessions restore
# against a state directory of its own in the runtime dir, which it
# removes once done. It resumes each session picked as __claude started
# it, from its directory, in a window of the tmux session it was in,
# which it makes again at the current window's size once it is gone,
# or of the current one for a session in none or folded away in a stack
# (in session stacks, which no key shows), then closes the gaps in the
# session numbers; with no backup to restore it opens no picker. The
# sessions of a stack come back in a stack: the first in a window of its
# session, each one after it into the stack, under its open pane, through
# the stack.sh of the tmux server's tree, as M-h opens a pane, and the
# one that was open opens again, as a click on its title opens it. The
# stack's other panes come back with it, each a shell in its directory,
# any # in it doubled for tmux's -c, or in the session's without one; one
# out of a stack opens nothing. A stand-in claude-sessions, the claude
# flake's, which its binds and preview name by store path, lists two
# backups into the directory start is handed, and picked, asked for the
# stacks' other panes, eight sessions for that directory: one with gh,
# jira, extra hosts and figma-mcp in session work and a plain one in
# session gone, both in rows from before the stacks, one in no session,
# one in session stacks, three of a stack in session 5, the second one
# open, and one in a stack in session 6 between two shells, the first
# open and in a directory holding a #, the second in none, then a shell
# out of a stack; a stand-in fzf records what it reads and the binds
# and preview it is handed, a stand-in tmux records what it is asked,
# refuses to make session work again, knows a 120x40 window, numbers the
# panes it opens, and names a tree whose stand-in stack.sh records what
# it is asked and opens a pane, and a stand-in renumbering says when it
# runs. The aliases load first, as in .zshrc, since they expand inside
# the functions: cd there is __cd, which takes no --.
mkdir -p "$HOME/restore/bin" "$HOME/restore/run" "$HOME/restore/tree/.config/tmux/scripts" \
  "$HOME/proj" "$HOME/proj2" "$HOME/proj3" "$HOME/proj4" "$HOME/proj5" "$HOME/proj6" "$HOME/proj7" \
  "$HOME/proj#8" "$HOME/proj9"
{
  printf 'a\t1\t%s\tgh,jira\tx.example\tnix-lsp,figma-mcp\twork\tA\n' "$HOME/proj"
  printf 'b\t1\t%s\t-\t-\t-\tgone\tB\n' "$HOME/proj2"
  printf 'c\t1\t%s\t-\t-\t-\t-\tC\t-\t-\n' "$HOME/proj3"
  printf 'd\t1\t%s\t-\t-\t-\tstacks\tD\t-\t-\n' "$HOME/proj4"
  printf 'e\t1\t%s\t-\t-\t-\t5\tE\tnew/%%20\t-\n' "$HOME/proj5"
  printf 'f\t1\t%s\t-\t-\t-\t5\tF\tnew/%%20\topen\n' "$HOME/proj6"
  printf 'g\t1\t%s\t-\t-\t-\t5\tG\tnew/%%20\t-\n' "$HOME/proj7"
  printf -- '-\t-\t%s\t-\t-\t-\t6\t-\tnew/%%30\topen\n' "$HOME/proj#8"
  printf 'h\t1\t%s\t-\t-\t-\t6\tH\tnew/%%30\t-\n' "$HOME/proj9"
  printf -- '-\t-\t-\t-\t-\t-\t6\t-\tnew/%%30\t-\n'
  printf -- '-\t-\t%s\t-\t-\t-\t-\t-\t-\t-\n' "$HOME/proj"
} >"$HOME/restore/rows"
printf '#!/bin/sh\ncase $1-$2 in restore-start) [ -e "$HOME/restore/none" ] && exit 1; echo "$3" > "$HOME/restore/dir"; printf "new\\nold\\n" > "$3/backups" ;; restore-picked) [ "$3" = "$(cat "$HOME/restore/dir")" ] && [ "$CLAUDE_SESSIONS_PANES" = 1 ] && cat "$HOME/restore/rows" ;; *) echo "$*" ;; esac\n' \
  >"$HOME/restore/bin/claude-sessions"
chmod +x "$HOME/restore/bin/claude-sessions"
printf '{ printf "%%s|" stack.sh "$@"; echo; } >>"$HOME/restore/calls"\nn=$(($(cat "$HOME/restore/n") + 1))\necho "$n" >"$HOME/restore/n"\necho "%%$n" >"$HOME/restore/active"\n' \
  >"$HOME/restore/tree/.config/tmux/scripts/stack.sh"
echo 0 >"$HOME/restore/n"
restore='. @zsh@/.config/shell/aliases.sh; . @zsh@/.config/shell/functions/cd.sh
  . @zsh@/.config/shell/functions/git.bash; . @zsh@/.config/shell/functions/claude.bash
  fzf() { cat > "$HOME/restore/listed"; printf "%s\n" "$@" > "$HOME/restore/fzf"; }
  opened() { n=$(($(<"$HOME/restore/n") + 1)); echo $n >"$HOME/restore/n"; echo "%$n" >"$HOME/restore/active"; echo "%$n"; }
  tmux() {
    { printf "%s|" "$@"; echo; } >>"$HOME/restore/calls"
    case $1 in
      show-environment) echo "PERMEANCE_TREE=$HOME/restore/tree" ;;
      display-message)
        case ${argv[-1]} in
          "#{window_width} #{window_height}") echo "120 40" ;;
          "#{window_id}") echo "@${argv[-2]#%}" ;;
          "#{pane_id}") cat "$HOME/restore/active" ;;
        esac ;;
      new-session) [ "$4" = work ] && return 1; opened ;;
      new-window) opened ;;
    esac
  }
  __tmux_renumber_sessions() { echo renumber; }
  __claude_sessions_save
  TMUX=x __claude_sessions_restore
  sd=$(<"$HOME/restore/dir") f=$(<"$HOME/restore/fzf")
  [[ $sd == "$HOME/restore/run/claude-restore."* && ! -e $sd ]] || echo "state dir $sd"
  cs=$HOME/restore/bin/claude-sessions
  for k in enter right left esc; do
    [[ $f == *"${k}:transform($cs restore key "?"$sd"?" $k {n} {+n})"* ]] || echo "no $k bind"
  done
  [[ $f == *"load:transform($cs restore load "?"$sd"?")"* ]] || echo "no load bind"
  [[ $f == *"$cs restore show "?"$sd"?" {n}"* ]] || echo "no preview"
  echo "listed $(<"$HOME/restore/listed")"
  touch "$HOME/restore/none"; rm "$HOME/restore/fzf"
  TMUX=x __claude_sessions_restore 2>/dev/null
  [ -e "$HOME/restore/fzf" ] && echo "a picker with no backup"
  for d in $HOME/restore/run/claude-restore.*(N); do echo "left $d"; done
  cat "$HOME/restore/calls"'
size="display-message|-p|#{window_width} #{window_height}|"
pane="-P|-F|#{pane_id}|"
case "$(CLAUDE_SANDBOX=0 XDG_RUNTIME_DIR=$HOME/restore/run STUB_PACKAGE=$HOME/restore PATH=$HOME/stub/bin:@jq@/bin:$PATH @zsh@/bin/zsh -f -c "$restore" | tr '\n' '#')" in
  "backup#claude: resumed A in $HOME/proj#claude: resumed B in $HOME/proj2#claude: resumed C in $HOME/proj3#claude: resumed D in $HOME/proj4#claude: resumed E in $HOME/proj5#claude: resumed F in $HOME/proj6#claude: resumed G in $HOME/proj7#claude: resumed H in $HOME/proj9#renumber#listed new#old#show-environment|-g|PERMEANCE_TREE|#$size#new-session|-d|-s|work|-x|120|-y|40|-c|$HOME/proj|$pane"*" $launch --resume a |#new-window|-d|-t|=work:|-c|$HOME/proj|${pane}CLAUDE_SANDBOX_ALLOW_GH=1 CLAUDE_SANDBOX_ALLOW_JIRA=1 CLAUDE_SANDBOX_NET_ALLOW=x.example CLAUDE_SANDBOX=0 CLAUDE_CONFIG_DIR=\$HOME/.claude-1 CLAUDE_PLUGINS=nix-lsp\\ figma-mcp "*" $launch --resume a |#$size#new-session|-d|-s|gone|-x|120|-y|40|-c|$HOME/proj2|${pane}CLAUDE_SANDBOX=0 CLAUDE_CONFIG_DIR=\$HOME/.claude-1 CLAUDE_PLUGINS='' "*" $launch --resume b |#new-window|-d|-c|$HOME/proj3|${pane}CLAUDE_SANDBOX=0 CLAUDE_CONFIG_DIR=\$HOME/.claude-1 CLAUDE_PLUGINS='' "*" $launch --resume c |#new-window|-d|-c|$HOME/proj4|${pane}CLAUDE_SANDBOX=0 CLAUDE_CONFIG_DIR=\$HOME/.claude-1 CLAUDE_PLUGINS='' "*" $launch --resume d |#$size#new-session|-d|-s|5|-x|120|-y|40|-c|$HOME/proj5|$pane"*" $launch --resume e |#display-message|-p|-t|%5|#{window_id}|#display-message|-p|-t|@5|#{pane_id}|#stack.sh|below|%5|$HOME/proj6|CLAUDE_SANDBOX=0 CLAUDE_CONFIG_DIR=\$HOME/.claude-1 CLAUDE_PLUGINS='' "*" $launch --resume f |#display-message|-p|-t|@5|#{pane_id}|#display-message|-p|-t|@5|#{pane_id}|#stack.sh|below|%6|$HOME/proj7|"*" $launch --resume g |#display-message|-p|-t|@5|#{pane_id}|#display-message|-p|-t|@5|#{pane_id}|#set-option|-w|-t|@5|@stack_to|%6|;|run-shell|-t|@5|-C|#{E:@stack_go}|#$size#new-session|-d|-s|6|-x|120|-y|40|-c|$HOME/proj##8|$pane#display-message|-p|-t|%8|#{window_id}|#display-message|-p|-t|@8|#{pane_id}|#stack.sh|below|%8|$HOME/proj9|"*" $launch --resume h |#display-message|-p|-t|@8|#{pane_id}|#display-message|-p|-t|@8|#{pane_id}|#stack.sh|below|%9|||#display-message|-p|-t|@8|#{pane_id}|#display-message|-p|-t|@8|#{pane_id}|#set-option|-w|-t|@8|@stack_to|%8|;|run-shell|-t|@8|-C|#{E:@stack_go}|#")
    ok "the session backup's restore picks in one fzf run by claude-sessions restore on a state dir it removes, and resumes each picked session with its connections and plugins, in its directory and tmux session, which it makes again once it is gone, one folded away in a stack in the current session, a stack's sessions in a stack again through the tmux server's stack.sh, with the stack's other panes as shells in their directories, the one that was open opened, and opens no picker with no backup"
    ;;
  *) fail "the session backup's restore does not pick in one fzf run by claude-sessions restore, or does not resume the sessions picked as they were started, a stack's in a stack with its other panes" ;;
esac

# The whole-backup restore (leader csa) lists the backups as csr does, in an
# fzf that marks nothing, previewed by claude-sessions restore show against a
# state directory of its own in the runtime dir, which it removes once done,
# and Enter prints the index of the backup under the cursor ({n}). It then
# opens every pane claude-sessions restore all writes for that backup, claude
# or not: a session resumed as csr resumes it, and a shell in its directory
# for each other pane, in a window of its own of its tmux session, which it
# makes again once it is gone, when out of a stack (where csr opens nothing),
# and in its stack when in one, the stack's open pane opened again. Leaving
# the picker opens nothing, and with no backup it opens no picker. A
# stand-in claude-sessions lists two backups and writes, for the second, a
# session in tmux session 7, a shell out of a stack in session 7, then a
# stack in session 8 of a shell, the open one, and a session; a stand-in fzf
# records what it reads and is handed, then picks the second backup as Enter
# does, or leaves; a stand-in tmux, as csr's, refuses to make a session it
# made before.
mkdir -p "$HOME/whole/bin" "$HOME/whole/run" "$HOME/whole/tree/.config/tmux/scripts" "$HOME/w1" "$HOME/w2" "$HOME/w3"
{
  printf 'a\t1\t%s\t-\t-\t-\t7\tA\t-\t-\n' "$HOME/w1"
  printf -- '-\t-\t%s\t-\t-\t-\t7\t-\t-\t-\n' "$HOME/w2"
  printf -- '-\t-\t%s\t-\t-\t-\t8\t-\tnew/%%40\topen\n' "$HOME/w3"
  printf 'b\t1\t%s\t-\t-\t-\t8\tB\tnew/%%40\t-\n' "$HOME/w1"
} >"$HOME/whole/rows"
printf '#!/bin/sh\ncase $1-$2 in restore-start) [ -e "$HOME/whole/none" ] && exit 1; echo "$3" > "$HOME/whole/dir"; printf "new\\nold\\n" > "$3/backups" ;; restore-all) [ "$3" = "$(cat "$HOME/whole/dir")" ] && [ "$4" = 1 ] && cat "$HOME/whole/rows" ;; *) echo "$*" ;; esac\n' \
  >"$HOME/whole/bin/claude-sessions"
chmod +x "$HOME/whole/bin/claude-sessions"
printf '{ printf "%%s|" stack.sh "$@"; echo; } >>"$HOME/whole/calls"\nn=$(($(cat "$HOME/whole/n") + 1))\necho "$n" >"$HOME/whole/n"\necho "%%$n" >"$HOME/whole/active"\n' \
  >"$HOME/whole/tree/.config/tmux/scripts/stack.sh"
echo 0 >"$HOME/whole/n"
whole='. @zsh@/.config/shell/aliases.sh; . @zsh@/.config/shell/functions/cd.sh
  . @zsh@/.config/shell/functions/git.bash; . @zsh@/.config/shell/functions/claude.bash
  fzf() { cat > "$HOME/whole/listed"; printf "%s\n" "$@" > "$HOME/whole/fzf"; [ -e "$HOME/whole/leave" ] && return 130; echo 1; }
  opened() { n=$(($(<"$HOME/whole/n") + 1)); echo $n >"$HOME/whole/n"; echo "%$n" >"$HOME/whole/active"; echo "%$n"; }
  tmux() {
    { printf "%s|" "$@"; echo; } >>"$HOME/whole/calls"
    case $1 in
      show-environment) echo "PERMEANCE_TREE=$HOME/whole/tree" ;;
      display-message)
        case ${argv[-1]} in
          "#{window_width} #{window_height}") echo "120 40" ;;
          "#{window_id}") echo "@${argv[-2]#%}" ;;
          "#{pane_id}") cat "$HOME/whole/active" ;;
        esac ;;
      new-session) [[ -e $HOME/whole/made-$4 ]] && return 1; : >"$HOME/whole/made-$4"; opened ;;
      new-window) opened ;;
    esac
  }
  __tmux_renumber_sessions() { echo renumber; }
  TMUX=x __claude_sessions_restore_all
  sd=$(<"$HOME/whole/dir") f=$(<"$HOME/whole/fzf")
  [[ $sd == "$HOME/whole/run/claude-restore."* && ! -e $sd ]] || echo "state dir $sd"
  [[ $f == *"enter:become(echo {n})"* ]] || echo "no enter bind"
  [[ $f == *"$HOME/whole/bin/claude-sessions restore show "?"$sd"?" {n}"* ]] || echo "no preview"
  [[ $f == *--multi* ]] && echo "a picker that marks"
  echo "listed $(<"$HOME/whole/listed")"
  mv "$HOME/whole/calls" "$HOME/whole/opened"
  touch "$HOME/whole/leave"
  TMUX=x __claude_sessions_restore_all
  touch "$HOME/whole/none"; rm "$HOME/whole/fzf"
  TMUX=x __claude_sessions_restore_all 2>/dev/null
  [ -e "$HOME/whole/fzf" ] && echo "a picker with no backup"
  [ -e "$HOME/whole/calls" ] && echo "panes opened once the picker was left"
  for d in $HOME/whole/run/claude-restore.*(N); do echo "left $d"; done
  cat "$HOME/whole/opened"'
case "$(CLAUDE_SANDBOX=0 XDG_RUNTIME_DIR=$HOME/whole/run STUB_PACKAGE=$HOME/whole PATH=$HOME/stub/bin:@jq@/bin:$PATH @zsh@/bin/zsh -f -c "$whole" | tr '\n' '#')" in
  "claude: resumed A in $HOME/w1#claude: resumed B in $HOME/w1#renumber#listed new#old#show-environment|-g|PERMEANCE_TREE|#$size#new-session|-d|-s|7|-x|120|-y|40|-c|$HOME/w1|$pane"*" $launch --resume a |#$size#new-session|-d|-s|7|-x|120|-y|40|-c|$HOME/w2|$pane#new-window|-d|-t|=7:|-c|$HOME/w2|$pane#$size#new-session|-d|-s|8|-x|120|-y|40|-c|$HOME/w3|$pane#display-message|-p|-t|%3|#{window_id}|#display-message|-p|-t|@3|#{pane_id}|#stack.sh|below|%3|$HOME/w1|"*" $launch --resume b |#display-message|-p|-t|@3|#{pane_id}|#display-message|-p|-t|@3|#{pane_id}|#set-option|-w|-t|@3|@stack_to|%3|;|run-shell|-t|@3|-C|#{E:@stack_go}|#")
    ok "the whole-backup restore picks a backup in an fzf that marks nothing, run on a state dir it removes, and opens every pane claude-sessions restore all writes for it: its sessions resumed as csr resumes them, and a shell in its directory for each other pane, in a window of its own of its tmux session out of a stack and in its stack in one, the open one opened; leaving the picker opens nothing, and it opens no picker with no backup"
    ;;
  *) fail "the whole-backup restore does not open every pane of the backup picked, claude or not, as it was, or opens some once the picker is left" ;;
esac
if @leaderAliases@/bin/leader-aliases @zsh@/.config/leader-aliases/leader.conf |
  awk -F "$sep" '$1 ~ /^csa +$/ && $5 == "__claude_sessions_restore_all" && $6 == "run" { found = 1 } END { exit !found }'; then
  ok "the bundled leader.conf runs __claude_sessions_restore_all with csa"
else
  fail "the bundled leader.conf does not run __claude_sessions_restore_all with csa"
fi

# ca asks Claude a quick question and prints the answer in this pane:
# the question, read with vared, reaches claude on stdin as typed,
# never run or taken for an option, and claude runs as Alt+H's does,
# with no tools, nothing saved, only the user's settings and no
# CLAUDE_CONFIG_DIR, so with the host's own profile, signed in with
# pass's claude/oauth-token in its environment alone, which the shell
# never gets; an empty question sends nothing. The claude is the claude
# flake's. Stand-ins: a claude that records what it got, in the package
# the stand-in nix builds, not on PATH, pass, and a vared that types the
# question.
mkdir -p "$HOME/ask/bin" "$HOME/ask/package/bin"
printf '#!/bin/sh\necho "config=$CLAUDE_CONFIG_DIR token=$CLAUDE_CODE_OAUTH_TOKEN $*" > "$HOME/ask/args"\ncat > "$HOME/ask/stdin"\necho Use ss -tlnp.\n' >"$HOME/ask/package/bin/claude"
printf '#!/bin/sh\n[ "$*" = "show claude/oauth-token" ] && echo sk-ant-oat01-fake\n' >"$HOME/ask/bin/pass"
chmod +x "$HOME/ask/package/bin/claude" "$HOME/ask/bin/pass"
ask='path=($HOME/ask/bin $HOME/stub/bin $path); export CLAUDE_CONFIG_DIR=$HOME/.claude-1 STUB_PACKAGE=$HOME/ask/package
  . @zsh@/.config/shell/functions/claude.bash
  vared() { typeset -g "$argv[-1]=$typed"; }
  typed= __claude_ask
  __claude_ask
  print -r -- "left=$CLAUDE_CONFIG_DIR,$CLAUDE_CODE_OAUTH_TOKEN"'
typed="-v what's on port \$(touch $HOME/asked) in \"a b\"?"
asked=$({
  typed=$typed @zsh@/bin/zsh -f -c "$ask" 2>/dev/null || :
  cat "$HOME/ask/args" "$HOME/ask/stdin" 2>/dev/null || :
} | tr '\n' '#')
if @leaderAliases@/bin/leader-aliases @zsh@/.config/leader-aliases/leader.conf |
  awk -F "$sep" '$1 ~ /^ca +$/ && $5 == "__claude_ask" && $6 == "run" { found = 1 } END { exit !found }'; then
  case "$asked" in
    "Use ss -tlnp.#left=$HOME/.claude-1,#config= token=sk-ant-oat01-fake -p "*"--tools  --strict-mcp-config --no-session-persistence --setting-sources user "*"#$typed#")
      if [ -e "$HOME/asked" ]; then
        fail "ca ran the question it was to send"
      else
        ok "ca has Claude answer a question in this pane, read as typed and sent on stdin to a claude with no tools, nothing saved, the host's profile and the token in pass, which the shell never gets, and sends nothing for an empty one"
      fi
      ;;
    *) fail "ca does not send the question as typed, on stdin, to a tool-less claude signed in with the token in pass, keeps the token in the shell, or sends an empty question: $asked" ;;
  esac
else
  fail "the bundled leader.conf does not bind ca to __claude_ask"
fi
