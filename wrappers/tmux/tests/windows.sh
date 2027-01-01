# shellcheck shell=bash
# A template: Nix fills in each @…@ with a store path, as its
# passthru.tests entry in ../default.nix gives them, before the check runs
# this file.
#
# The windows, end to end. Each test starts the tmux under test, the wrapper
# on the bundled tmux.conf, attaches a client to it in the one pane of a
# config-less tmux, which plays the terminal, and types each key there as
# Alacritty sends it: alacritty.toml's CSI-u sequences, and xterm's modifiers
# for the keys it leaves alone; it clicks the bar there too. Then it reads
# where the client is, what the sessions hold and what the client drew. A
# test's lines are joined into one, which its expected line spells out. The
# smoke test (../default.nix) has the rest: a name dragged along the bar, M-t
# in a full session, C-M-Enter and M-S-<n> closing up the numbers of the
# session a window leaves, and Ctrl+Alt+<n>.

# tmux-boost, which the tools' hooks, popups and keys run, on the PATH of
# every server the test starts, as the wrapper's launcher puts it there.
PATH=@tmux@/bin:@tmuxBoost@/bin:$PATH
esc=$(printf '\033')

# Each test's tmux runs on a socket directory of its own: kill-server returns
# before the server has exited, and a server on its way out drops the clients
# that reach it.
fresh() { TMUX_TMPDIR=$(mktemp -d) && export TMUX_TMPDIR; }

# serve ARGS…: starts the tmux under test, with F12 bound to the signal press
# waits on, then runs ARGS, tmux commands with \; between them. A test that
# opens a shell in a pane makes it sh first: the default shell, the zsh
# wrapper, would load the whole .zshrc, which only slows the test down.
serve() {
  fresh
  tmux start-server \; bind -n F12 wait-for -S typed \; "$@"
}

# sh: the shell those tests open, a copy of bash named sh. tmux names a
# window's program by its argv[0] on Linux but by the file run on macOS (as
# longprogram's, below), where the sh on the PATH, a link to bash, would name
# M-n's new windows bash.
mkdir "$HOME/shell"
cp "$(command -v bash)" "$HOME/shell/sh"
sh=$HOME/shell/sh

# outer ARGS…: the config-less tmux, whose one pane is the client's terminal.
outer() { @plainTmux@/bin/tmux -L term "$@"; }

# attach SESSION [COLUMNS ROWS]: a client on SESSION, in a terminal of
# COLUMNS x ROWS (80x10 unless given), drawing UTF-8 (-u), which the build has
# no locale for, and 24-bit colour (-T RGB), as Alacritty takes them; $client
# names it.
attach() {
  tmux set-hook -g client-attached 'wait-for -S attached'
  outer -f /dev/null new-session -d -x "${2:-80}" -y "${3:-10}" "env -u TMUX tmux -u -T RGB attach -t =$1"
  timeout 10 tmux wait-for attached
  client=$(tmux list-clients -F '#{client_name}')
}

# send BYTES…: types each key into the client, as the terminal sends it
# (printf %b escapes).
send() {
  local key
  for key; do
    # shellcheck disable=SC2046 # a byte per argument
    outer send-keys -H $(printf '%b' "$key" | od -An -tx1)
  done
}

# press BYTES…: sends the keys, then F12, and waits for its signal: tmux has
# run every binding typed before it, run-shell included. Not while a popup is
# open, which takes the keys.
press() {
  send "$@" '\033[24~'
  timeout 10 tmux wait-for typed
}

# until_ WANT COMMAND…: waits up to 5 s for COMMAND to print WANT, then
# prints what it prints.
until_() {
  local want=$1
  shift
  for _ in $(seq 50); do
    [ "$("$@")" = "$want" ] && break
    sleep 0.1
  done
  "$@"
}

# on: the session and window the client is on.
on() { tmux list-clients -F '#S:#I' 2>/dev/null || true; }

# layout: every session's windows, each as <session>:<index><name>, its panes
# by their @n when any has one, * on the client's window and on each window's
# active pane.
layout() {
  tmux list-windows -a -F '#S:#I#W#{?#{&&:#{window_active},#{session_attached}},*,}#{?#{P:#{@n}},(#{P:#{@n}#{?pane_active,*,}#{?loop_last_flag,,|}}),}' 2>/dev/null |
    paste -sd' ' -
}

# white: the text the client draws white on the bar's first line, each run
# trimmed, joined by |: its session's number, then the current window.
white() {
  outer capture-pane -e -p -S 0 -E 0 | awk -v e="$esc" '
    function end() {
      gsub(/^ +| +$/, "", run)
      if (run != "") out = out (out == "" ? "" : "|") run
      run = ""
    }
    {
      n = split($0, part, e "\\[")
      for (i = 1; i <= n; i++) {
        text = part[i]
        if (i > 1) {
          m = index(text, "m")
          sgr = substr(text, 1, m - 1)
          text = substr(text, m + 1)
          if (sgr ~ /^(38;|39$|0?$)/) {
            end()
            white = sgr == "38;2;255;255;255"
          }
        }
        if (white) run = run text
      }
      end()
      print out
    }'
}

# finish: ends the terminal's tmux, then the one under test, which, killed
# first, would end the client and so the terminal's tmux, which a kill-server
# could then find going.
finish() {
  outer kill-server 2>/dev/null || true
  tmux kill-server 2>/dev/null || true
}

# Ctrl+<n> goes to window <n>, and pressed there, back to the window the
# client came from, when it came from one, which it hasn't once the session
# starts; with no window <n>, to the last window, and pressed there, back.
# Ctrl+0 is window 10. Alacritty sends them as CSI-u <n> with Ctrl (5). Each
# line is the key, the window the client is on, then what the bar draws
# white once it shows that window: the client's session, then the window.
selected=$(
  serve new-session -d -s 1 -n a sleep 60 \; new-window -d -t =1: -n b sleep 60 \; \
    new-window -d -t =1: -n c sleep 60 \; new-window -d -t =1: -n d sleep 60
  attach 1
  for n in 1 3 3 3 9 9 1 0; do
    press "\033[$((48 + n));5u"
    printf 'C-%s %s %s\n' "$n" "$(on)" "$(until_ "1|$(tmux display -p -t =1: '#I #W')" white)"
  done
  finish
) || true
selected=$(printf '%s\n' "$selected" | tr '\n' ';')
expected='C-1 1:1 1|1 a;C-3 1:3 1|3 c;C-3 1:1 1|1 a;C-3 1:3 1|3 c;C-9 1:4 1|4 d;C-9 1:3 1|3 c;C-1 1:1 1|1 a;C-0 1:4 1|4 d;'
if [ "$selected" = "$expected" ]; then
  ok "Ctrl+<n> goes to window <n> and, pressed there, back where the client came from, to the last window when there is no window <n>, Ctrl+0 to window 10, and the bar draws the window it goes to white"
else
  fail "Ctrl+1 at the start, Ctrl+3 three times, Ctrl+9 twice, Ctrl+1 and Ctrl+0 in windows a to d left '$selected', expected '$expected'"
fi

# Alt+<n> goes to session <n>, and pressed there, back to the session the
# client came from, when it came from one, which it hasn't once it attaches;
# with no session <n>, it does nothing. Alt+0 is session 10. The terminals
# send it as ESC <n>, on macOS too, where Option+<n> would type a character
# (../keys.nix); it is written \e here, as \033 before a digit would read as
# one more octal digit. Each line is the key, then the session and window the
# client is on.
went=$(
  serve new-session -d -s 1 -n a sleep 60 \; new-session -d -s 2 -n b sleep 60 \; \
    new-session -d -s 3 -n c sleep 60 \; new-session -d -s 10 -n d sleep 60
  attach 1
  for n in 1 3 3 3 2 9 0 0; do
    press "\\e$n"
    printf 'M-%s %s\n' "$n" "$(on)"
  done
  finish
) || true
went=$(printf '%s\n' "$went" | tr '\n' ';')
expected='M-1 1:1;M-3 3:1;M-3 1:1;M-3 3:1;M-2 2:1;M-9 2:1;M-0 10:1;M-0 2:1;'
if [ "$went" = "$expected" ]; then
  ok "Alt+<n>, as the terminals send it, goes to session <n> and, pressed there, back where the client came from, nowhere when there is no session <n>, and Alt+0 to session 10"
else
  fail "Alt+1 at the start, Alt+3 three times, Alt+2, Alt+9 and Alt+0 twice in sessions 1, 2, 3 and 10 left '$went', expected '$expected'"
fi

# C-PgDn and C-PgUp, M-PageDown and M-PageUp, and M-Down and M-Up go to the
# next and the previous window, round from the last to the first and back.
# Alacritty sends them with xterm's modifiers: 5 for Ctrl, 3 for Alt. Each
# line is the key, then the window the client is on.
stepped=$(
  serve new-session -d -s 1 -n a sleep 60 \; new-window -d -t =1: -n b sleep 60 \; \
    new-window -d -t =1: -n c sleep 60
  attach 1
  for key in C-PgDn=6\;5~ C-PgDn=6\;5~ C-PgDn=6\;5~ C-PgUp=5\;5~ M-PageDown=6\;3~ \
    M-PageUp=5\;3~ M-PageUp=5\;3~ M-Down=1\;3B M-Up=1\;3A M-Up=1\;3A; do
    press "\033[${key#*=}"
    printf '%s %s\n' "${key%%=*}" "$(on)"
  done
  finish
) || true
stepped=$(printf '%s\n' "$stepped" | tr '\n' ';')
expected='C-PgDn 1:2;C-PgDn 1:3;C-PgDn 1:1;C-PgUp 1:3;M-PageDown 1:1;M-PageUp 1:3;M-PageUp 1:2;M-Down 1:3;M-Up 1:2;M-Up 1:1;'
if [ "$stepped" = "$expected" ]; then
  ok "C-PgDn/C-PgUp, M-PageDown/M-PageUp and M-Down/M-Up go to the next and previous window, round from the last to the first and back"
else
  fail "the next and previous window keys from window 1 of 3 left '$stepped', expected '$expected'"
fi

# Ctrl+Shift+PageDown, Ctrl+Shift+Down and Ctrl+Shift+K move the current
# window one place right, and Ctrl+Shift+PageUp, Ctrl+Shift+Up and
# Ctrl+Shift+J one place left, the client following it; from either end tmux
# goes round, and the window trades places with the one at the other end.
# Alacritty sends the first four with xterm's modifier for Ctrl+Shift, 6, and
# the letters as CSI-u. Each line is the key, then the windows, * on the
# client's.
swapped=$(
  serve new-session -d -s 1 -n a sleep 60 \; new-window -d -t =1: -n b sleep 60 \; \
    new-window -d -t =1: -n c sleep 60
  attach 1
  for key in C-S-PageDown=6\;6~ C-S-Down=1\;6B C-S-k=107\;6u C-S-PageUp=5\;6~ C-S-Up=1\;6A C-S-j=106\;6u; do
    press "\033[${key#*=}"
    printf '%s %s\n' "${key%%=*}" "$(layout)"
  done
  finish
) || true
swapped=$(printf '%s\n' "$swapped" | tr '\n' ';')
expected='C-S-PageDown 1:1b 1:2a* 1:3c;C-S-Down 1:1b 1:2c 1:3a*;C-S-k 1:1a* 1:2c 1:3b;C-S-PageUp 1:1b 1:2c 1:3a*;C-S-Up 1:1b 1:2a* 1:3c;C-S-j 1:1a* 1:2b 1:3c;'
if [ "$swapped" = "$expected" ]; then
  ok "Ctrl+Shift+PageDown/Down/K and Ctrl+Shift+PageUp/Up/J move the window one place right or left, the client following it, and from either end trade it with the window at the other"
else
  fail "the window move keys on a of a, b, c left '$swapped', expected '$expected'"
fi

# Ctrl+Shift+<n> moves the current window to window <n>'s place, that one
# taking its place, and the client follows it; pressed in window <n>, it
# trades places with the window the client came from, when it came from one;
# with no window <n>, the window moves after the last. Ctrl+Shift+0 is window
# 10. Alacritty sends them as CSI-u <n> with Ctrl+Shift (6). Each line is the
# key, then the windows, * on the client's. And the window moved flashes: the
# client draws its name bold, then plain once @wflash goes, a quarter of a
# second on. Ctrl+Shift+0's is read, once the flash of the key before it is
# over (@wflash goes then, and not before: the keys come less than a quarter
# of a second apart, and each one's timer ends only its own flash, as the
# test after this one checks), from what the client writes to its terminal,
# recorded as it goes (pipe-pane), as a flash this short can be over before
# any capture of the screen: each time it draws the moved window, b when in
# bold and - when not, those in a row alike as one.
moved=$(
  serve new-session -d -s 1 -n a sleep 60 \; new-window -d -t =1: -n b sleep 60 \; \
    new-window -d -t =1: -n c sleep 60
  attach 1
  for n in 1 3 3 2; do
    press "\033[$((48 + n));6u"
    printf 'C-S-%s %s\n' "$n" "$(layout)"
  done
  until_ '' tmux show -gqv @wflash >/dev/null
  outer pipe-pane -O "cat >>'$HOME/drawn'"
  press '\033[48;6u'
  printf 'C-S-0 %s\n' "$(layout)"
  # shellcheck disable=SC2329 # until_ runs it
  flashes() {
    sed "s/$esc\[[34][89][0-9;]*m//g" "$HOME/drawn" |
      grep -ao "$esc\[1m3 a\|3 a" | sed "s/^$esc.*/b/; s/^3 a$/-/" | uniq | paste -sd' ' -
  }
  printf 'flash %s\n' "$(until_ 'b -' flashes)"
  finish
) || true
moved=$(printf '%s\n' "$moved" | tr '\n' ';')
expected='C-S-1 1:1a* 1:2b 1:3c;C-S-3 1:1c 1:2b 1:3a*;C-S-3 1:1a* 1:2b 1:3c;C-S-2 1:1b 1:2a* 1:3c;C-S-0 1:1b 1:2c 1:3a*;flash b -;'
if [ "$moved" = "$expected" ]; then
  ok "Ctrl+Shift+<n> moves the window to window <n>'s place, back where it came from in window <n>, after the last with no window <n>, the client following it, and flashes its name bold"
else
  # The bytes the client drew up to each 3 a, ESC shown as ^[: they tell a
  # bold sent in another form from no bold sent, as when its redraw came after
  # the quarter second. On macOS CI the flash went missing (flash -) while the
  # timer of a key before Ctrl+Shift+0 could still end it.
  echo '  what the client drew up to each 3 a:'
  cat -v "$HOME/drawn" | grep -o '.\{0,60\}3 a' | sed 's/^/    /' || true
  fail "Ctrl+Shift+1 at the start, Ctrl+Shift+3 twice, Ctrl+Shift+2 and Ctrl+Shift+0 on a, b, c, then how the moved window was drawn, left '$moved', expected '$expected'"
fi

# A Ctrl+Shift+<n> pressed less than a quarter of a second after the one
# before keeps its flash for its whole quarter second: the timer of the one
# before ends only its own flash, which the later key has replaced. When it
# ended whichever flash was on, the later key's ended early, and on macOS CI
# before the client had drawn it (flash - above). Ctrl+Shift+2 and
# Ctrl+Shift+0 are typed together, so that both their timers are due once
# both keys have run, Ctrl+Shift+2's first, and each change tmux makes to
# @wflash is logged as it comes (after-set-option): set by each key, then
# unset once, by Ctrl+Shift+0's timer, once its flash is over. The wait after
# @wflash goes lets any timer left due add its unset to the log.
overlapped=$(
  serve new-session -d -s 1 -n a sleep 60 \; new-window -d -t =1: -n b sleep 60 \; \
    new-window -d -t =1: -n c sleep 60 \; \
    set-hook -g after-set-option 'if -F "#{==:#{hook_argument_0},@wflash}" { set -gaF @wlog "#{?@wflash,set,unset};" }'
  attach 1
  press '\033[50;6u\033[48;6u'
  printf '%s|' "$(layout)"
  until_ '' tmux show -gqv @wflash >/dev/null
  sleep 0.5
  tmux show -gqv @wlog
  finish
) || true
expected='1:1b 1:2c 1:3a*|set;set;unset;'
if [ "$overlapped" = "$expected" ]; then
  ok "a Ctrl+Shift+<n> pressed within a quarter of a second of the one before keeps its flash for its whole quarter second: the one before's timer ends only its own flash"
else
  fail "Ctrl+Shift+2 and Ctrl+Shift+0 typed together on a of a, b, c left the windows and the changes to @wflash '$overlapped', expected '$expected'"
fi

# M-t opens a window right after the current one, in the directory of the
# pane it is pressed in, a # in it included, and the client goes to it; the
# windows after it move one place right. Alacritty sends it as ESC t. Each
# line is the windows, each by its @n, + for a new one, * on the client's,
# and the folder of its pane.
opened=$(
  mkdir "$HOME/one #S" "$HOME/two #S"
  serve set -g default-shell "$sh" \; new-session -d -s 1 -c "$HOME/one ##S" sleep 60 \; \
    set -w @n a \; new-window -d -t =1: -c "$HOME/two ##S" sleep 60 \; set -w -t =1:2 @n b
  attach 1
  windows() {
    tmux list-windows -t =1 -F '#I#{?@n,#{@n},+}#{?window_active,*,}:#{b:pane_current_path}' | paste -sd' ' -
  }
  press '\033t'
  windows
  tmux select-window -t =1:3
  press '\033t'
  windows
  finish
) || true
opened=$(printf '%s\n' "$opened" | tr '\n' ';')
expected='1a:one #S 2+*:one #S 3b:two #S;1a:one #S 2+:one #S 3b:two #S 4+*:two #S;'
if [ "$opened" = "$expected" ]; then
  ok "M-t opens a window right after the current one, in the directory of the pane it is pressed in, # included, the client going to it"
else
  fail "M-t on a, then on b, the last, left '$opened', expected '$expected'"
fi

# M-n opens a new session between the client's session and the next one: the
# new session takes the number after the client's, the sessions from that
# number on moving one number up, and the client goes to it. From the last
# session, the new one comes after it; from a session without a number, after
# the last, in tmux alone while the numbers run 1..N, and through
# tmux-boost sessions new with a session 0. Alacritty sends M-n as ESC n.
# Each line is the key, then the windows, * on the client's: a new session's
# window runs sh, which names it.
added=$(
  serve set -g default-shell "$sh" \; new-session -d -s 1 -n a sleep 60 \; \
    new-session -d -s 2 -n b sleep 60 \; new-session -d -s 3 -n c sleep 60 \; \
    new-session -d -s work -n w sleep 60
  attach 1
  step() {
    press "$2"
    printf '%s %s\n' "$1" "$(until_ "$3" layout)"
  }
  step M-n '\033n' '1:1a 2:1sh* 3:1b 4:1c work:1w'
  tmux switch-client -c "$client" -t =4
  step M-n '\033n' '1:1a 2:1sh 3:1b 4:1c 5:1sh* work:1w'
  tmux switch-client -c "$client" -t =work
  step M-n '\033n' '1:1a 2:1sh 3:1b 4:1c 5:1sh 6:1sh* work:1w'
  tmux new-session -d -s 0 -n z sleep 60 \; switch-client -c "$client" -t =work
  step M-n '\033n' '0:1z 1:1a 2:1sh 3:1b 4:1c 5:1sh 6:1sh 7:1sh* work:1w'
  finish
) || true
added=$(printf '%s\n' "$added" | tr '\n' ';')
expected='M-n 1:1a 2:1sh* 3:1b 4:1c work:1w;M-n 1:1a 2:1sh 3:1b 4:1c 5:1sh* work:1w;M-n 1:1a 2:1sh 3:1b 4:1c 5:1sh 6:1sh* work:1w;M-n 0:1z 1:1a 2:1sh 3:1b 4:1c 5:1sh 6:1sh 7:1sh* work:1w;'
if [ "$added" = "$expected" ]; then
  ok "M-n opens a session between the client's and the next one, the sessions after it moving one number up, after the last from the last session or from one without a number, with a session 0 too, and the client goes to it"
else
  fail "M-n on 1 of 1, 2, 3 and work, on 4, the last, on work, then on work with a session 0, left '$added', expected '$expected'"
fi

# M-w closes the current pane and goes to the next, or to the previous from
# the last; M-W goes to the previous, or to the next from the first. A pane
# alone in its window closes the window, the windows going the same way and
# closing up their numbers. A session's last window closes the session, the
# client going to the previous session, or from the first to the last, and
# the sessions close up their numbers, which the session-closed hook does in
# the background; and the last of all ends tmux. Alacritty sends them as
# ESC w and ESC W. Each line is the key, then the windows as layout shows
# them, a window's panes by their @n, or whether tmux still runs.
closed=$(
  serve new-session -d -s 1 -n a sleep 60 \; set -p @n p1 \; split-window -t =1:a sleep 60 \; \
    set -p @n p2 \; split-window -t =1:a sleep 60 \; set -p @n p3 \; select-pane -t =1:a.2 \; \
    new-window -d -t =1: -n b sleep 60 \; new-window -d -t =1: -n c sleep 60 \; \
    new-window -d -t =1: -n d sleep 60 \; new-window -d -t =1: -n e sleep 60 \; \
    new-session -d -s 2 -n x sleep 60 \; new-session -d -s 3 -n y sleep 60
  attach 1
  # step NAME BYTES WANT: presses the key, then prints its name and the
  # windows, once they are WANT or 5 s on.
  step() {
    press "$2"
    printf '%s %s\n' "$1" "$(until_ "$3" layout)"
  }
  step M-w '\033w' '1:1a*(p1|p3*) 1:2b 1:3c 1:4d 1:5e 2:1x 3:1y'
  step M-w '\033w' '1:1a*(p1*) 1:2b 1:3c 1:4d 1:5e 2:1x 3:1y'
  tmux split-window -t =1:a sleep 60 \; set -p @n p4 \; split-window -t =1:a sleep 60 \; \
    set -p @n p5 \; select-pane -t =1:a.2
  step M-W '\033W' '1:1a*(p1*|p5) 1:2b 1:3c 1:4d 1:5e 2:1x 3:1y'
  step M-W '\033W' '1:1a*(p5*) 1:2b 1:3c 1:4d 1:5e 2:1x 3:1y'
  step M-W '\033W' '1:1b* 1:2c 1:3d 1:4e 2:1x 3:1y'
  tmux select-window -t =1:2
  step M-w '\033w' '1:1b 1:2d* 1:3e 2:1x 3:1y'
  step M-W '\033W' '1:1b* 1:2e 2:1x 3:1y'
  tmux select-window -t =1:2
  step M-w '\033w' '1:1b* 2:1x 3:1y'
  tmux switch-client -c "$client" -t =2
  step M-w '\033w' '1:1b* 2:1y'
  step M-W '\033W' '1:1y*'
  send '\033w'
  # shellcheck disable=SC2329 # until_ runs it
  alive() { if tmux has-session 2>/dev/null; then echo up; else echo gone; fi; }
  printf 'M-w %s\n' "$(until_ gone alive)"
  finish
) || true
closed=$(printf '%s\n' "$closed" | tr '\n' ';')
expected='M-w 1:1a*(p1|p3*) 1:2b 1:3c 1:4d 1:5e 2:1x 3:1y;M-w 1:1a*(p1*) 1:2b 1:3c 1:4d 1:5e 2:1x 3:1y;M-W 1:1a*(p1*|p5) 1:2b 1:3c 1:4d 1:5e 2:1x 3:1y;M-W 1:1a*(p5*) 1:2b 1:3c 1:4d 1:5e 2:1x 3:1y;M-W 1:1b* 1:2c 1:3d 1:4e 2:1x 3:1y;M-w 1:1b 1:2d* 1:3e 2:1x 3:1y;M-W 1:1b* 1:2e 2:1x 3:1y;M-w 1:1b* 2:1x 3:1y;M-w 1:1b* 2:1y;M-W 1:1y*;M-w gone;'
if [ "$closed" = "$expected" ]; then
  ok "M-w and M-W close a pane, a window or a session and go to the next or previous one, the other way at an end, the numbers closing up, and the last one ends tmux"
else
  fail "M-w and M-W on the middle, last and first panes, windows and sessions left '$closed', expected '$expected'"
fi

# C-M-S-Enter moves the current window to the end of the previous session,
# and C-M-Enter to the end of the next, round from the first to the last and
# back; M-S-<n> moves it to session <n>, under its own number there, the
# windows from that number on moving up, and does nothing for its own
# session or a session there isn't. The client follows the window. A window
# that was its session's last closes that session, and the sessions close up
# their numbers. Alacritty sends C-M-Enter and C-M-S-Enter as CSI-u Enter
# with Ctrl+Alt (7) and Ctrl+Alt+Shift (8), and M-S-<n> as CSI-u <n> with
# Alt+Shift (4). Each line is the key, then the windows, * on the client's.
carried=$(
  serve new-session -d -s 1 -n a sleep 60 \; new-window -d -t =1: -n b sleep 60 \; \
    new-session -d -s 2 -n c sleep 60 \; new-session -d -s 3 -n d sleep 60 \; \
    new-session -d -s 4 -n e sleep 60 \; new-window -d -t =4: -n f sleep 60
  attach 1
  step() {
    press "$2"
    printf '%s %s\n' "$1" "$(until_ "$3" layout)"
  }
  step C-M-S-Enter '\033[13;8u' '1:1b 2:1c 3:1d 4:1e 4:2f 4:3a*'
  step C-M-Enter '\033[13;7u' '1:1b 1:2a* 2:1c 3:1d 4:1e 4:2f'
  step M-S-1 '\033[49;4u' '1:1b 1:2a* 2:1c 3:1d 4:1e 4:2f'
  step M-S-5 '\033[53;4u' '1:1b 1:2a* 2:1c 3:1d 4:1e 4:2f'
  tmux switch-client -c "$client" -t =2
  step C-M-S-Enter '\033[13;8u' '1:1b 1:2a 1:3c* 2:1d 3:1e 3:2f'
  tmux switch-client -c "$client" -t =2
  step M-S-3 '\033[51;4u' '1:1b 1:2a 1:3c 2:1d* 2:2e 2:3f'
  finish
) || true
carried=$(printf '%s\n' "$carried" | tr '\n' ';')
expected='C-M-S-Enter 1:1b 2:1c 3:1d 4:1e 4:2f 4:3a*;C-M-Enter 1:1b 1:2a* 2:1c 3:1d 4:1e 4:2f;M-S-1 1:1b 1:2a* 2:1c 3:1d 4:1e 4:2f;M-S-5 1:1b 1:2a* 2:1c 3:1d 4:1e 4:2f;C-M-S-Enter 1:1b 1:2a 1:3c* 2:1d 3:1e 3:2f;M-S-3 1:1b 1:2a 1:3c 2:1d* 2:2e 2:3f;'
if [ "$carried" = "$expected" ]; then
  ok "C-M-S-Enter and C-M-Enter move the window to the previous and next session, round from the first to the last and back, M-S-<n> to session <n> under its own number, but not to its own or a missing one, the client following it, and a session left empty closes"
else
  fail "C-M-S-Enter and C-M-Enter on a from 1 of 4 sessions, M-S-1 and M-S-5 there, C-M-S-Enter on 2's only window, then M-S-3 on the next, left '$carried', expected '$expected'"
fi

# Alt+Shift+Enter opens a picker of every window of every session but the
# stacks session (tmux-boost windows pick) in a popup, a row
# <session><window name> each, the client's under the cursor. The client
# goes to each window the cursor goes to, in another session too, and stays
# there once Enter or Escape closes the picker. Alacritty sends
# Alt+Shift+Enter as CSI-u Enter with Alt+Shift (4). The popup runs in the
# default shell, the zsh wrapper, which runs tmux-boost from its PATH, as
# for real. The keys go to fzf in the popup, not to tmux's bindings, so each
# step waits for its effect, as press can't. The lines are the picker's rows, its count first, without the
# gutter, which fzf draws on every row, the cursor's in another colour; then
# each key and where the client is after it, the first Tab on the window
# after the client's, where the cursor was, and after Enter and Escape
# whether the picker is still open.
picked=$(
  PATH=@fzf@/bin:$PATH serve new-session -d -s 1 -n a sleep 60 \; new-window -d -t =1: -n b sleep 60 \; \
    new-window -d -t =1: -n 'c d' sleep 60 \; new-session -d -s 2 -n e sleep 60 \; \
    new-session -d -s stacks -n s sleep 60 \; select-window -t =1:2
  attach 1 80 20
  # rows: the lines inside the popup's box, but empty ones, each trimmed and
  # without the gutter.
  # shellcheck disable=SC2329 # popup and until_ run it
  rows() {
    outer capture-pane -p |
      awk -F'│' 'NF == 3 { sub(/^ *(▌)? */, "", $2); sub(/ +$/, "", $2); if ($2 != "") print $2 }' |
      paste -sd'|' -
  }
  # shellcheck disable=SC2329 # until_ runs it
  popup() { if [ -n "$(rows)" ]; then echo open; else echo closed; fi; }
  send '\033[13;4u'
  until_ '4/4|1a|1b|1c d|2e' rows
  send '\t'
  printf 'Tab %s\n' "$(until_ 1:3 on)"
  send '\t'
  printf 'Tab %s\n' "$(until_ 2:1 on)"
  send '\033[Z'
  printf 'S-Tab %s\n' "$(until_ 1:3 on)"
  send '\r'
  printf 'Enter %s %s\n' "$(until_ closed popup)" "$(on)"
  send '\033[13;4u'
  until_ '4/4|1a|1b|1c d|2e' rows >/dev/null
  send '\t'
  printf 'Tab %s\n' "$(until_ 2:1 on)"
  send '\033'
  printf 'Escape %s %s\n' "$(until_ closed popup)" "$(on)"
  finish
) || true
picked=$(printf '%s\n' "$picked" | tr '\n' ';')
expected='4/4|1a|1b|1c d|2e;Tab 1:3;Tab 2:1;S-Tab 1:3;Enter closed 1:3;Tab 2:1;Escape closed 2:1;'
if [ "$picked" = "$expected" ]; then
  ok "Alt+Shift+Enter picks among every session's windows but the stacks session's, from the client's, and the client goes to each one the cursor does and stays there when Enter or Escape closes the picker"
else
  fail "Alt+Shift+Enter from b of 1 (a, b, c d) and 2 (e), with a stacks session, then Tab, Tab, Shift+Tab, Enter, and again, Tab and Escape, left '$picked', expected '$expected'"
fi

# A click on a window's name in the bar goes to that window, and one on the
# space between two names to the nearer: each name's click range takes the
# space at each of its ends. The clicks are typed as the terminal sends them,
# SGR mouse reports of a press and a release, 0.4 s apart: a press within
# 0.3 s of the last is a double click. Each line is where the client is after
# a click: on 2 b, on the space before 3 c, then on the space after 2 b.
clicked=$(
  serve new-session -d -s 1 -n a sleep 60 \; new-window -d -t =1: -n b sleep 60 \; \
    new-window -d -t =1: -n c sleep 60
  attach 1 40 8
  bar() { outer capture-pane -p -S 0 -E 0; }
  # shellcheck disable=SC2329 # until_ runs it
  drawn() { case "$(bar)" in *'3 c'*) echo yes ;; esac }
  until_ yes drawn >/dev/null
  b=$(bar)
  before=${b%%2 b*}
  two=$((${#before} + 1))
  for column in "$two" $((two + 4)) $((two + 3)); do
    press "\033[<0;$column;1M" "\033[<0;$column;1m"
    on
    sleep 0.4
  done
  finish
) || true
clicked=$(printf '%s\n' "$clicked" | tr '\n' ';')
if [ "$clicked" = '1:2;1:3;1:2;' ]; then
  ok "a click on a window's name in the bar goes to it, and one between two names to the nearer"
else
  fail "clicks on 2 b, on the space before 3 c and on the space after 2 b left the client on '$clicked', expected '1:2;1:3;1:2;'"
fi

# A window shows the name the labeller (packages/tmux-session-name) gives it,
# in place of its program's, which it shows cut to 6 characters while it has
# none. The labeller runs a second after the client attaches and after each
# window switch, and names a window whose panes say no more than their folder
# after it, with no model call; a window in / gets no name. It is built
# without its model (../default.nix), so a call to it would fail rather than
# run. The program is a copy of bash, longprogram, which tmux names alike on
# Linux, by its argv[0], and on macOS, by the file run, and which writes
# once: tmux renames a window as its pane writes. Window 2's pane is a shell,
# which goes to another folder once the windows have their names, and
# Ctrl+2 names it again. Each line is the window list as the client draws
# it, two spaces between windows: once named, then after the switch.
named=$(
  mkdir "$HOME/bin" "$HOME/api" "$HOME/docs" "$HOME/notes"
  cp "$(command -v bash)" "$HOME/bin/longprogram"
  run="exec '$HOME/bin/longprogram' -c 'echo up; sleep 60; :'"
  PATH=@tmuxSessionName@/bin:$PATH serve set -g default-shell "$sh" \; \
    new-session -d -s 1 -c "$HOME/api" "$run" \; new-window -d -t =1: -c "$HOME/docs" \; \
    new-window -d -t =1: -c / "$run"
  attach 1
  # listed: the window list on the bar, after the session numbers and label.
  # shellcheck disable=SC2329 # until_ runs it
  listed() { outer capture-pane -p -S 0 -E 0 | sed 's/ *$//; s/.*   //'; }
  until_ '1 api  2 docs  3 longpr' listed
  tmux send-keys -t =1:2 "cd '$HOME/notes'" Enter
  until_ notes tmux display -p -t =1:2 '#{b:pane_current_path}' >/dev/null
  press '\033[50;5u'
  until_ '1 api  2 notes  3 longpr' listed
  finish
) || true
named=$(printf '%s\n' "$named" | tr '\n' ';')
expected='1 api  2 docs  3 longpr;1 api  2 notes  3 longpr;'
if [ "$named" = "$expected" ]; then
  ok "a window shows the labeller's name for it, its folder's, in place of its program's, which it shows cut to 6 characters while it has none, and a window switch names it again"
else
  fail "the window list of windows in api, docs and /, once named, then after window 2 went to notes and Ctrl+2, was '$named', expected '$expected'"
fi
