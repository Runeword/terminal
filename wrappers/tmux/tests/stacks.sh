# shellcheck shell=bash
# A template: Nix fills in each @…@ with a store path, as its
# passthru.tests entry in ../default.nix gives them, before the check runs
# this file.
#
# The stacks (tools/stacks.conf, and tmux-tools stack, which runs their steps
# and headers), end to end: M-h opening the pane below into a stack,
# Alt+Shift+Z stacking a column and unstacking it, Ctrl+Tab and Ctrl+Shift+Tab
# going through a stack's panes, as a click on a header's title and M-w/M-W in
# a stack do, the headers listing the stack's titles, and the lock the steps
# take turns on. The smoke test (../default.nix) has the rest of tmux.conf.

# Each test sets the PATH of its own $(…), which ShellCheck takes for a change
# that is lost.
# shellcheck disable=SC2030,SC2031

# tmux-tools, which the stack's keys and headers run, on the PATH of every
# server the tests start, as the wrapper's launcher puts it there; and flock,
# which holds the steps' lock in one of them.
PATH=@utilLinux@/bin:@tmuxTools@/bin:$PATH

# Each test's tmux runs on a socket directory of its own: kill-server returns
# before the server has exited, and a server on its way out drops the clients
# that reach it.
fresh() { TMUX_TMPDIR=$(mktemp -d) && export TMUX_TMPDIR; }
# What one key does: its binding, read from its whole table (since tmux
# 3.7 a list-keys that matches a single key shows it as a status message
# instead of printing it), or, for a key that runs a tool's action
# (run-shell -C '#{@<action>}', tools/*.conf), the commands the action
# holds, which are those the key held itself before the actions.
binding() {
  fresh
  bound=$(@tmux@/bin/tmux start-server \; list-keys -T "$1" \; kill-server 2>/dev/null |
    while read -r _ _ _ key rest; do
      if [ "$key" = "$2" ]; then printf '%s\n' "$rest"; fi
    done)
  case $bound in
    'run-shell -C "#{@'*'}"')
      action=${bound#'run-shell -C "#{@'}
      action=${action%'}"'}
      fresh
      @tmux@/bin/tmux start-server \; show -gv "@$action" \; kill-server 2>/dev/null
      ;;
    *) printf '%s\n' "$bound" ;;
  esac
}

# M-h opens the pane below through tmux-tools stack, which puts it into a
# stack by default (its below step, tested below), in the pane's directory,
# its # doubled for -c (tested below); M-V, where it opened before, is
# left to the programs.
below="$(binding root M-h)|$(binding root M-V)"
case "$below" in
  'run-shell "'*'tmux-tools stack below #{pane_id} #{q;q/h:pane_current_path}"|') ok "M-h opens the pane below through tmux-tools stack, in the pane's directory, and M-V is left to the programs" ;;
  *) fail "M-h|M-V are '$below'" ;;
esac

# Switching in a stack runs no shell: Ctrl+Tab and Ctrl+Shift+Tab, a
# click on a header's title and M-w/M-W name the pane to open, and
# tmux runs @stack_go's commands alone (tested below).
switching="$(binding root C-Tab)|$(binding root C-BTab)|$(binding root MouseDown1Pane)|$(binding root M-w)|$(binding root M-W)"
case "$switching" in
  *"tmux-tools stack"*) fail "a key that switches in a stack still runs a step of tmux-tools stack: '$switching'" ;;
  *'@stack_to "#{E:@stack_next}"'*'run-shell -C "#{E:@stack_go}"'*'|'*'@stack_to "#{E:@stack_prev}"'*'run-shell -C "#{E:@stack_go}"'*'|'*'@stack_to "#{E:@stack_line}"'*'run-shell -C -t = "#{E:@stack_go}"'*'|'*'@stack_to "#{E:@stack_shut_next}"'*'run-shell -C "#{E:@stack_close}"'*'|'*'@stack_to "#{E:@stack_shut_prev}"'*'run-shell -C "#{E:@stack_close}"'*) ok "Ctrl+Tab, Ctrl+Shift+Tab, a click on a header's title and M-w/M-W switch a stack's panes without a shell" ;;
  *) fail "Ctrl+Tab|Ctrl+Shift+Tab|MouseDown1Pane|M-w|M-W are '$switching'" ;;
esac

# Alt+Shift+Z stacks the focused pane's column: that pane stays open,
# and the column's other panes fold into a header above it, which
# lists the stack's titles one per line, the open pane's last in a
# stack of two and on the middle line in a stack of three, as the
# client draws them: a title on each line, with no line between two,
# each plain, with no line before or after it, nothing left after it
# of a longer title it replaced, and the open pane's white while it
# has the focus. The border under the header is drawn
# whole in the focus colour, and no row at the window's bottom edge
# goes to a border title: the panes fill the window. Each title starts
# with its pane's number, its place in the stack, which closes up when
# a pane closes, as window numbers do. The previous pane's title is
# right above the open pane's, and in a stack of three the next
# pane's right under it (the test after this one has bigger stacks). A
# folded pane leaves the window for the stacks session. From a lone
# pane M-h opens a pane below into a stack with it, stacks being the
# default, M-h again opens one more into the stack, a click on a
# folded pane's title opens that pane, the third line's, under the
# open pane's, then the first line's, above it, Ctrl+Tab and
# Ctrl+Shift+Tab go through the stack's panes in their order,
# Ctrl+Tab opening the title under the open pane's and moving each
# title a line up, round the list, as it goes down a column, the focus
# doesn't stay on the header, M-w closes the open pane and opens the
# next, a click on the open pane's title focuses it from a pane beside
# the stack, a client sent to the stacks
# session goes on to session 1, stacks gets no color, a stack whose
# folded pane is killed is down to one pane and unstacks itself, and
# Alt+Shift+Z in a stack of three unstacks it, its panes back in their
# order, spread out evenly. A stack whose header stops gives its
# folded panes back, and one whose window closes takes them with it.
# Each step shows the window's panes, H for the header, O for the
# stack's open pane and P for another, each with its height and a * on
# the focused one, then how many panes wait in the stacks session, and
# pane-border-indicators. The window is 50x16, its panes shells named
# by their titles; the keys are pressed through an attached client and
# the clicks typed into it, as in the tests above. -u: the client draws
# the lines as UTF-8, which the build has no locale for; -T RGB: it
# draws the colours as they are set.
stacks=$(
  PATH=@tmux@/bin:$PATH
  fresh
  tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w \; \
    resize-window -t =1: -x 50 -y 16 \; set-hook -g client-attached 'wait-for -S attached'
  @plainTmux@/bin/tmux -L outer -f /dev/null new-session -d -x 50 -y 22 'env -u TMUX tmux -u -T RGB attach -t =1'
  timeout 10 tmux wait-for attached
  client=$(tmux list-clients -F '#{client_name}')
  # shellcheck disable=SC2046 # a byte per argument
  ev() { @plainTmux@/bin/tmux -L outer send-keys -H $(printf '\033[<%s;%s;%s%s' "$@" | od -An -tx1); }
  # shellcheck disable=SC2329 # until_ runs it
  st() {
    printf '%s|%s|%s\n' \
      "$(tmux list-panes -t =1:w -F '#{?@stack_members,H,#{?@stack_head,O,P}}#{pane_height}#{?pane_active,*,}' | paste -sd, -)" \
      "$(tmux list-panes -s -t =stacks -F x 2>/dev/null | wc -l)" "$(tmux show -wqv -t =1:w pane-border-indicators)"
  }
  # until_ <want> <command…>: wait up to 5 s for the command to print
  # <want>, and print what it prints.
  until_() {
    want=$1
    shift
    for _ in $(seq 50); do
      [ "$("$@")" = "$want" ] && break
      sleep 0.1
    done
    "$@"
  }
  header() { tmux list-panes -t =1:w -F '#{?@stack_members,#{pane_id},}' | grep .; }
  # The header's lines as it draws them, from the top, with a * after
  # a line drawn in white.
  # shellcheck disable=SC2329 # until_ runs it
  drawn() {
    tmux -u capture-pane -e -p -t "$(header)" | awk '{
      w = index($0, "38;2;255;255;255") ? "*" : ""
      gsub(/\033\[[0-9;:]*m/, "")
      gsub(/─/, "-")
      print substr($0, 1, 12) w
    }' | paste -sd'|' -
  }
  # The client's first three lines under the bar's two.
  # shellcheck disable=SC2329 # until_ runs it
  client() { @plainTmux@/bin/tmux -L outer -u capture-pane -p | sed -n '3,5p' | sed 's/─/-/g' | cut -c1-12 | paste -sd'|' -; }
  # The line under the header as the client draws it: how many ─, then
  # the colours they are drawn in.
  # shellcheck disable=SC2329 # until_ runs it
  under() {
    row=$((3 + $(tmux display -p -t "$(header)" '#{pane_height}')))
    @plainTmux@/bin/tmux -L outer -u capture-pane -e -p | sed -n "$row"p | awk '{
      n = gsub(/─/, "-")
      c = ""
      while (match($0, /38;2;[0-9]+;[0-9]+;[0-9]+/)) {
        split(substr($0, RSTART + 5, RLENGTH - 5), v, ";")
        c = c sprintf(" #%02x%02x%02x", v[1], v[2], v[3])
        $0 = substr($0, RSTART + RLENGTH)
      }
      print n c
    }'
  }
  name() { tmux select-pane -t "$(tmux display -p -t =1:w '#{pane_id}')" -T "$1"; }
  focused() { tmux display -p -t =1:w '#{pane_title}'; }
  name one
  tmux send-keys -K -c "$client" M-h
  until_ 'H2,O13*|1|off' st
  name two
  until_ ' 1 one | 2 two *' drawn
  tmux send-keys -K -c "$client" M-h
  until_ 'H3,O12*|2|off' st
  name three
  until_ ' 2 two | 3 three *| 1 one ' drawn
  name 'three and a longer title'
  until_ ' 2 two | 3 three and*| 1 one ' drawn >/dev/null
  name three
  until_ ' 2 two | 3 three *| 1 one ' drawn
  until_ ' 2 two| 3 three| 1 one' client
  until_ '50 #4a4aa8' under
  # The header's first line is the window's first, under the bar's
  # two: one is on its third, under the open pane's title, round the
  # stack from three, and then, two open, on its first, above it.
  ev 0 5 5 M
  ev 0 5 5 m
  until_ ' 3 three | 1 one *| 2 two ' drawn
  tmux send-keys -K -c "$client" C-Tab
  focused
  until_ ' 1 one | 2 two *| 3 three ' drawn
  sleep 0.4 # a press within 0.3 s of the last is a second click
  ev 0 5 3 M
  ev 0 5 3 m
  until_ ' 3 three | 1 one *| 2 two ' drawn
  tmux send-keys -K -c "$client" C-Tab
  focused
  until_ ' 1 one | 2 two *| 3 three ' drawn
  for key in C-Tab C-BTab; do
    tmux send-keys -K -c "$client" "$key"
    focused
  done
  tmux select-pane -t "$(header)"
  until_ two focused
  tmux send-keys -K -c "$client" M-w
  until_ 'H2,O13*|1|off' st
  until_ ' 1 one | 2 three *' drawn
  # With the focus on a pane beside the stack, the open pane's title is
  # grey, and a click on it, on the header's last line, focuses the
  # open pane.
  beside=$(tmux split-window -h -f -d -t =1:w -P -F '#{pane_id}')
  tmux select-pane -t "$beside"
  until_ ' 1 one | 2 three ' drawn
  ev 0 5 4 M
  ev 0 5 4 m
  until_ three focused
  until_ ' 1 one | 2 three *' drawn
  tmux kill-pane -t "$beside"
  tmux switch-client -c "$client" -t =stacks
  until_ 1 tmux list-clients -F '#S'
  printf 'colors 1:%s stacks:%s\n' "$(tmux display -p -t =1: '#{@color}' | cut -c1)" "$(tmux display -p -t =stacks: '#{@color}')"
  tmux kill-pane -t "$(tmux list-panes -s -t =stacks -F '#{pane_id}')"
  until_ 'P16*|0|' st
  tmux split-window -t =1:w \; split-window -t =1:w \; select-pane -t =1:w.2
  until_ 'P8,P3*,P3|0|' st
  tmux send-keys -K -c "$client" M-Z
  until_ 'H3,O12*|2|off' st
  tmux send-keys -K -c "$client" M-Z
  until_ 'P5,P5*,P4|0|' st
  tmux send-keys -K -c "$client" M-Z
  until_ 'H3,O12*|2|off' st
  # The header's process stops: its folded panes come back, spread
  # out while the header still holds its share, which then goes to the
  # open pane (tmux gives the rows an even split leaves over to the
  # first panes, the header among them).
  kill "$(tmux display -p -t "$(header)" '#{pane_pid}')"
  until_ 'P8*,P3,P3|0|' st
  tmux new-window -d -t =1: -n x \; send-keys -K -c "$client" M-Z
  until_ 'H3,O12*|2|off' st
  tmux kill-window -t =1:w
  until_ 1 tmux list-sessions -F '#S'
  @plainTmux@/bin/tmux -L outer kill-server
  tmux kill-server
) || true
stacks=$(printf '%s\n' "$stacks" | tr '\n' ';')
expected='H2,O13*|1|off; 1 one | 2 two *;H3,O12*|2|off; 2 two | 3 three *| 1 one ; 2 two | 3 three *| 1 one ; 2 two| 3 three| 1 one;50 #4a4aa8; 3 three | 1 one *| 2 two ;two; 1 one | 2 two *| 3 three ; 3 three | 1 one *| 2 two ;two; 1 one | 2 two *| 3 three ;three;two;two;H2,O13*|1|off; 1 one | 2 three *; 1 one | 2 three ;three; 1 one | 2 three *;1;colors 1:# stacks:;P16*|0|;P8,P3*,P3|0|;H3,O12*|2|off;P5,P5*,P4|0|;H3,O12*|2|off;P8*,P3,P3|0|;H3,O12*|2|off;1;'
if [ "$stacks" = "$expected" ]; then
  ok "M-h stacks a lone pane with the pane below and Alt+Shift+Z a column's panes, the focused one open under a list of the stack's titles, its own last in a stack of two and in the middle in a stack of three, white while it has the focus, the previous one right above it and the next one right under it, which Ctrl+Tab opens, each a plain line led by its pane's number in the stack, with no line between two and nothing of a longer title left after a shorter one, the border under them in the focus colour end to end and no empty row at the window's bottom, folded panes waiting in a session of their own, which a click or Ctrl+Tab opens, M-h adds to and M-w closes; Alt+Shift+Z unstacks them in order, and a stack ends with its last pane but one, its header or its window"
else
  fail "M-h on a lone pane, M-h again, the header, then once the open pane's title grew and shrank back, the client and the line under the header, a click on the third title, Ctrl+Tab and the header, a click on the first title, Ctrl+Tab and the header, Ctrl+Tab and Ctrl+Shift+Tab, the focus on the header, M-w, a click on the open title from a pane beside the stack, a client on stacks, the colors, a folded pane killed, Alt+Shift+Z twice on a column of three, the header's process killed, then its window closed, left '$stacks', expected '$expected'"
fi

# The open pane's title is on the header's middle line, the lower of
# the two middle ones with an even count, as in the stack of two
# above, where it is the last: the previous pane's right above it,
# the next pane's right under it, and the others on round the stack
# from those, up from the previous and down from the next, so that
# the stack reads in its order from the top, as its column did. A
# stack grows from a lone pane, a, to five, b to e, each new pane open
# as M-h opens it (the below step, from run-shell), then c, in the
# middle of the order, and a, its first, open in turn as a switch
# opens them (@stack_go). Then Ctrl+Tab, as its binding runs
# @stack_go, opens b, the title right under a's, each title going a
# line up, and Ctrl+Shift+Tab a again, the title right above b's, each
# going a line down: they went the other way, the inverse of the
# column. Each line is the header's, as drawn in the test above.
middle=$(
  PATH=@tmux@/bin:$PATH
  fresh
  tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w -x 80 -y 30
  until_() {
    want=$1
    shift
    for _ in $(seq 50); do
      [ "$("$@")" = "$want" ] && break
      sleep 0.1
    done
    "$@"
  }
  # shellcheck disable=SC2329 # drawn runs it
  header() { tmux list-panes -t =1:w -F '#{?@stack_members,#{pane_id},}' | grep .; }
  # shellcheck disable=SC2329 # until_ runs it
  drawn() {
    tmux -u capture-pane -e -p -t "$(header)" | awk '{
      w = index($0, "38;2;255;255;255") ? "*" : ""
      gsub(/\033\[[0-9;:]*m/, "")
      print substr($0, 1, 12) w
    }' | paste -sd'|' -
  }
  cur() { tmux display -p -t =1:w '#{pane_id}'; }
  name() { tmux select-pane -t "$(cur)" -T "$1"; }
  below() { tmux run-shell "tmux-tools stack below $(cur)"; }
  open() { tmux set -Fw -t "$(cur)" @stack_to "$1" \; run-shell -t "$(cur)" -C '#{E:@stack_go}'; }
  name a
  a=$(cur)
  below
  name b
  until_ ' 1 a | 2 b *' drawn
  below
  name c
  c=$(cur)
  until_ ' 2 b | 3 c *| 1 a ' drawn
  below
  name d
  until_ ' 2 b | 3 c | 4 d *| 1 a ' drawn
  below
  name e
  until_ ' 3 c | 4 d | 5 e *| 1 a | 2 b ' drawn
  open "$c"
  until_ ' 1 a | 2 b | 3 c *| 4 d | 5 e ' drawn
  open "$a"
  until_ ' 4 d | 5 e | 1 a *| 2 b | 3 c ' drawn
  open '#{E:@stack_next}'
  until_ ' 5 e | 1 a | 2 b *| 3 c | 4 d ' drawn
  open '#{E:@stack_prev}'
  until_ ' 4 d | 5 e | 1 a *| 2 b | 3 c ' drawn
  tmux kill-server
) || true
middle=$(printf '%s\n' "$middle" | tr '\n' ';')
expected=' 1 a | 2 b *; 2 b | 3 c *| 1 a ; 2 b | 3 c | 4 d *| 1 a ; 3 c | 4 d | 5 e *| 1 a | 2 b ; 1 a | 2 b | 3 c *| 4 d | 5 e ; 4 d | 5 e | 1 a *| 2 b | 3 c ; 5 e | 1 a | 2 b *| 3 c | 4 d ; 4 d | 5 e | 1 a *| 2 b | 3 c ;'
if [ "$middle" = "$expected" ]; then
  ok "a stack's header lists the open pane's title on its middle line, the lower of the two middle ones with an even count, the last with two, the previous pane's right above it, the next pane's right under it and the others on round the stack from those, so that Ctrl+Tab opens the title under the open pane's and Ctrl+Shift+Tab the one above it"
else
  fail "the header of a stack grown by M-h from a lone pane to two, three, four and five panes, each new one open, then with its third and its first open, then after Ctrl+Tab and Ctrl+Shift+Tab, drew '$middle', expected '$expected'"
fi

# The below step with a directory and a command opens the new pane
# running that command there, into a stack as M-h opens one, which is
# how leader cl opens a claude under the shell and the restore of
# Claude's sessions builds a stack again (claude.bash): a lone pane, a,
# stacks with b, then c goes into the stack, each command holding
# quotes, a $ and spaces, and each directory a space. The step runs as
# tmux-stack, the name claude.bash runs tmux-tools stack by. Then the
# stack's panes and its open one, by name, and where b and c ran.
ran=$(
  PATH=@tmux@/bin:$PATH
  fresh
  mkdir "$HOME/b dir" "$HOME/c dir"
  tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w -x 80 -y 30
  cur() { tmux display -p -t =1:w '#{pane_id}'; }
  below() { tmux-stack below "$(cur)" "$HOME/$1 dir" "printf '%s\n' \"\$PWD\" >\"\$HOME/ran-$1\"; exec sleep 60"; }
  who() { case $1 in "$a") echo a ;; "$b") echo b ;; "$c") echo c ;; *) echo "$1" ;; esac }
  a=$(cur)
  below b
  b=$(cur)
  below c
  c=$(cur)
  header=$(tmux list-panes -t =1:w -F '#{?@stack_members,#{pane_id},}' | grep .)
  panes=""
  for m in $(tmux show -pqv -t "$header" @stack_members); do
    panes="$panes $(who "$m")"
  done
  echo "${panes# }|$(who "$(tmux show -pqv -t "$header" @stack_open)")"
  for n in b c; do
    for _ in $(seq 50); do
      [ -s "$HOME/ran-$n" ] && break
      sleep 0.1
    done
    sed "s|^$HOME/||" "$HOME/ran-$n"
  done
  tmux kill-server
) || true
ran=$(printf '%s\n' "$ran" | tr '\n' ';')
if [ "$ran" = 'a b c|c;b dir;c dir;' ]; then
  ok "tmux-stack below with a directory and a command opens the new pane running the command there, whole, into a stack with the pane, as the restore of Claude's sessions builds one again"
else
  fail "a lone pane, then tmux-stack below twice with a directory and a command left the stack's panes and its open one, then where the new panes ran, as '$ran', expected 'a b c|c;b dir;c dir;'"
fi

# M-h opens the new pane in the directory of the pane it is pressed
# in, not the session's: from a lone pane, into the stack it makes
# with it, from that stack's open pane, into the stack, and from a
# pane in a column of two, split off. Each pane's shell goes to a
# directory of its own first, as a cd does, each named with a space
# and a #S, which -c would expand to the session's name: M-h passes
# it with its # doubled. M-h is pressed through an attached client,
# as in the tests above, and the new pane is the window's active one
# once that is no longer the pane it was pressed in. Each is shown by
# its folder alone, as the paths may go through a symlink.
dirs=$(
  PATH=@tmux@/bin:$PATH
  fresh
  mkdir "$HOME/start" "$HOME/one #S" "$HOME/two #S" "$HOME/three #S"
  tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w -c "$HOME/start" \; \
    set-hook -g client-attached 'wait-for -S attached'
  @plainTmux@/bin/tmux -L outer -f /dev/null new-session -d -x 50 -y 40 'env -u TMUX tmux attach -t =1'
  timeout 10 tmux wait-for attached
  client=$(tmux list-clients -F '#{client_name}')
  until_() {
    want=$1
    shift
    for _ in $(seq 50); do
      [ "$("$@")" = "$want" ] && break
      sleep 0.1
    done
    "$@"
  }
  # The folder of <window>'s active pane, none while that is <pane>.
  # shellcheck disable=SC2329 # until_ runs it
  here() { tmux display -p -t "$1" "#{?#{==:#{pane_id},$2},,#{b:pane_current_path}}"; }
  # mh <window> <dir>: the window's active pane goes to $HOME/<dir>,
  # then M-h, and the folder of the pane it opens.
  mh() {
    pane=$(tmux display -p -t "$1" '#{pane_id}')
    tmux send-keys -t "$pane" "cd '$HOME/$2'" Enter
    until_ "$2" here "$1" "" >/dev/null
    tmux send-keys -K -c "$client" M-h
    until_ "$2" here "$1" "$pane"
  }
  mh '=1:w' 'one #S'
  mh '=1:w' 'two #S'
  column=$(tmux new-window -t =1: -P -F '#{window_id}')
  tmux split-window -v -t "$column"
  mh "$column" 'three #S'
  @plainTmux@/bin/tmux -L outer kill-server
  tmux kill-server
) || true
dirs=$(printf '%s\n' "$dirs" | tr '\n' ';')
if [ "$dirs" = 'one #S;two #S;three #S;' ]; then
  ok "M-h opens the new pane in the directory of the pane it is pressed in, # included, into a stack from a lone pane and from a stack's open pane, and split off in a column of two"
else
  fail "M-h from a lone pane, from its stack's open pane, then from a pane in a column of two, each in a directory of its own, opened the new panes in '$dirs', expected 'one #S;two #S;three #S;'"
fi

# M-h's stacks are the default but in a column of panes side by side.
# From a zoomed pane alone in its column, beside a column of two, the
# window unzooms and the pane's own column stacks, the pane below open:
# zoomed, the pane spanned the window, and a column read from that
# held no pane, which left an empty header. In the column of two, side
# by side as Alt+Shift+Z unstacks a stack, the pane below splits off,
# 8 lines high, out of the stack, and in the stack it goes into it.
# The below step runs from run-shell, as M-h runs it. Each step shows
# the window's panes as in the test above, H for the header, O for the
# stack's open pane and P for another, each with its height and a * on
# the focused one, then how many panes wait in the stacks session, and
# pane-border-indicators; the first also whether the window is zoomed.
opened=$(
  PATH=@tmux@/bin:$PATH
  fresh
  tmux start-server \; set -g default-shell "$(command -v sh)" \; \
    new-session -d -s 1 -n w -x 50 -y 30 \; split-window -h -t =1:w \; \
    split-window -v -t =1:w.1 \; select-pane -t =1:w.3 \; resize-pane -Z -t =1:w.3
  # shellcheck disable=SC2329 # until_ runs it
  st() {
    printf '%s|%s|%s\n' \
      "$(tmux list-panes -t =1:w -F '#{?@stack_members,H,#{?@stack_head,O,P}}#{pane_height}#{?pane_active,*,}' | paste -sd, -)" \
      "$(tmux list-panes -s -t =stacks -F x 2>/dev/null | wc -l)" "$(tmux show -wqv -t =1:w pane-border-indicators)"
  }
  until_() {
    want=$1
    shift
    for _ in $(seq 50); do
      [ "$("$@")" = "$want" ] && break
      sleep 0.1
    done
    "$@"
  }
  below() { tmux run-shell "tmux-tools stack below $1"; }
  below "$(tmux display -p -t =1:w '#{pane_id}')"
  printf 'zoomed %s ' "$(tmux display -p -t =1:w '#{window_zoomed_flag}')"
  until_ 'P15,P14,H2,O27*|1|off' st
  below "$(tmux display -p -t =1:w.2 '#{pane_id}')"
  until_ 'P15,P5,P8*,H2,O27|1|off' st
  below "$(tmux list-panes -t =1:w -F '#{?@stack_head,#{pane_id},}' | grep .)"
  until_ 'P15,P5,P8,H3,O26*|2|off' st
  tmux kill-server
) || true
opened=$(printf '%s\n' "$opened" | tr '\n' ';')
expected='zoomed 0 P15,P14,H2,O27*|1|off;P15,P5,P8*,H2,O27|1|off;P15,P5,P8,H3,O26*|2|off;'
if [ "$opened" = "$expected" ]; then
  ok "M-h stacks a zoomed pane alone in its column, the window unzoomed, splits the pane below off 8 lines high in a column of panes side by side, and adds to a stack"
else
  fail "M-h from a zoomed pane alone in its column beside a column of two, in that column, then in the stack, left '$opened', expected '$expected'"
fi

# M-h takes the window from a lone pane to its stack, and from a stack
# to one pane more, in one step each: the new pane comes in where it
# stays, as Ctrl+Tab opens a folded pane. It was split off the pane at
# half its height, then moved up under the header as that pane folded,
# the header 17 lines high for a moment on the way. A hook records each
# layout the window takes, after the call that made it, its panes by
# number, as in the test above. The new pane gets its session's
# environment as it is when M-h opens it, as a pane split off there
# does: the second M-h comes once the stacks session holds the first
# pane folded, the session's STACKTEST changed in between.
steps=$(
  PATH=@tmux@/bin:$PATH
  fresh
  tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w -x 50 -y 30
  tmux set-hook -ga window-layout-changed "if -F '#{==:#{session_name},1}' { run-shell \"echo '#{P/i:#{?@stack_members,H,#{?@stack_head,O,P}}#{pane_height}#{?pane_active,*,} }' >>$HOME/layouts\" }"
  # shellcheck disable=SC2329 # until_ runs it
  st() { tmux list-panes -t =1:w -F '#{?@stack_members,H,#{?@stack_head,O,P}}#{pane_height}#{?pane_active,*,}' | paste -sd, -; }
  until_() {
    want=$1
    shift
    for _ in $(seq 50); do
      [ "$("$@")" = "$want" ] && break
      sleep 0.1
    done
    "$@"
  }
  below() { tmux run-shell "tmux-tools stack below $(tmux display -p -t =1:w '#{pane_id}')"; }
  # shellcheck disable=SC2016 # the pane's shell expands it
  said() { tmux send-keys -t "$(tmux display -p -t =1:w '#{pane_id}')" 'echo "$STACKTEST" >>'"$HOME/env" Enter; }
  : >"$HOME/layouts"
  tmux set-environment -t =1 STACKTEST one
  below
  until_ 'H2,O27*' st >/dev/null
  sleep 0.5
  uniq "$HOME/layouts" | sed 's/ *$//' | paste -sd'|' -
  said
  : >"$HOME/layouts"
  tmux set-environment -t =1 STACKTEST two
  below
  until_ 'H3,O26*' st >/dev/null
  sleep 0.5
  uniq "$HOME/layouts" | sed 's/ *$//' | paste -sd'|' -
  said
  until_ 'one two' sh -c "paste -sd' ' - <$HOME/env 2>/dev/null"
  tmux kill-server
) || true
steps=$(printf '%s\n' "$steps" | tr '\n' ';')
expected='H2 O27*;H3 O26*;one two;'
if [ "$steps" = "$expected" ]; then
  ok "M-h takes the window from a lone pane to its stack and from a stack to one pane more in one step each, the new pane shown only where it stays, with its session's environment as it is then"
else
  fail "the layouts M-h took a window through from a lone pane, then in its stack, and the STACKTEST of each new pane were '$steps', expected '$expected'"
fi

# M-h's new pane opens folded in a window of its own, opened right
# after the stack's window, which moves the windows after it one
# number up, and then moved to the stacks session: the windows of the
# session keep their numbers, with no gap where that window was, from
# a lone pane in the first of three windows, then from its stack.
numbers=$(
  PATH=@tmux@/bin:$PATH
  fresh
  tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n a \; \
    new-window -d -t =1: -n b \; new-window -d -t =1: -n c
  for _ in lone stack; do
    tmux run-shell "tmux-tools stack below $(tmux display -p -t =1:a '#{pane_id}')"
    tmux list-windows -t =1 -F '#I#W' | paste -sd' ' -
  done
  tmux kill-server
) || true
numbers=$(printf '%s\n' "$numbers" | tr '\n' ';')
if [ "$numbers" = '1a 2b 3c;1a 2b 3c;' ]; then
  ok "M-h in a session's first window keeps the numbers of the windows after it, from a lone pane and from a stack"
else
  fail "M-h in window 1 of a b c, from a lone pane, then from its stack, left the windows '$numbers', expected '1a 2b 3c;1a 2b 3c;'"
fi

# The header keeps up with changes that come while it draws. tmux
# keeps no event that no one waits for, so a header that started its
# wait only once it had drawn would miss them, as one did on a channel
# (wait-for -S marks a channel no one waits on, and a second signal
# unmarks it): the focus moved off the stack, a split-window and a
# select-pane, and its title stayed white, as on a slow macOS runner.
# Here the focus moves off the stack while the header draws, its event
# fired again in the same command. The header is made slow for one
# draw, whatever it is written in, by a tmux on the server's PATH
# alone: the header's call, the one that waits for its event (wait-for
# -E), passes its output on but holds the line "." that ends the read
# back for a second, having said so ($slowed). The header has read the
# stack and started its wait in that call, and draws once the line
# comes. The open pane's title has to turn grey all the same, and the
# hold to have happened. The header settles before it is made slow;
# the stack is made from run-shell, as in the test below. awk, which
# the shell header drew with, was made slow the same way, which a
# header that draws without awk would pass untested.
missed=$(
  PATH=@tmux@/bin:$PATH
  fresh
  slow=$HOME/slow slowed=$HOME/slowed real=$(command -v tmux)
  mkdir "$HOME/shim"
  # shellcheck disable=SC2016 # for the shim to expand
  {
    printf '#!%s\n' "$(command -v sh)"
    printf 'case "$*" in *"wait-for -E"*) ;; *) exec %s "$@" ;; esac\n' "$real"
    printf 'rm %s 2>/dev/null || exec %s "$@"\n' "$slow" "$real"
    printf '%s "$@" | while IFS= read -r line; do\n' "$real"
    printf '  [ "$line" != . ] || { : >%s; sleep 1; }\n' "$slowed"
    printf '  printf "%%s\\n" "$line"\n'
    printf 'done\n'
  } >"$HOME/shim/tmux"
  chmod +x "$HOME/shim/tmux"
  tmux start-server \; set -g default-shell "$(command -v sh)" \; \
    set-environment -g PATH "$HOME/shim:$PATH" \; new-session -d -s 1 -n w
  until_() {
    want=$1
    shift
    for _ in $(seq 50); do
      [ "$("$@")" = "$want" ] && break
      sleep 0.1
    done
    "$@"
  }
  header() { tmux list-panes -t =1:w -F '#{?@stack_members,#{pane_id},}' | grep .; }
  # shellcheck disable=SC2329 # until_ runs it
  drawn() {
    tmux -u capture-pane -e -p -t "$(header)" | awk '{
      w = index($0, "38;2;255;255;255") ? "*" : ""
      gsub(/\033\[[0-9;:]*m/, "")
      gsub(/─/, "-")
      print substr($0, 1, 12) w
    }' | paste -sd'|' -
  }
  one=$(tmux display -p -t =1:w '#{pane_id}')
  tmux select-pane -t "$one" -T one \; run-shell "tmux-tools stack toggle $one ''"
  tmux select-pane -t "$(tmux display -p -t =1:w '#{pane_id}')" -T two
  until_ ' 1 one | 2 two *' drawn
  beside=$(tmux split-window -h -f -d -t =1:w -P -F '#{pane_id}')
  sleep 0.5
  until_ ' 1 one | 2 two *' drawn
  : >"$slow"
  tmux set-hook -E "@stack$(header)"
  for _ in $(seq 50); do
    [ -e "$slowed" ] && break
    sleep 0.1
  done
  tmux select-pane -t "$beside" \; set-hook -E "@stack$(header)"
  until_ ' 1 one | 2 two ' drawn
  [ -e "$slowed" ] && echo slowed
  tmux kill-server
) || true
missed=$(printf '%s\n' "$missed" | tr '\n' ';')
expected=' 1 one | 2 two *; 1 one | 2 two *; 1 one | 2 two ;slowed;'
if [ "$missed" = "$expected" ]; then
  ok "a stack's list keeps up with changes that come while it draws: the focus moving off the stack turns the open pane's title grey"
else
  fail "a stack's list before and after a pane opened beside it, then after the focus moved there with its header's event fired twice while it drew slowly, left '$missed', expected '$expected'"
fi

# A header draws again with one tmux call, which reads the stack and
# every pane's title and starts its wait, and runs no step while
# its stack is in line with its panes; and a change wakes the header of
# the stack it changes, once, and no other. A draw took five calls, a
# the shell sync step's among them, and set an option at each draw, which
# redraws every client: a header showed a switch ~60 ms after the key
# on Linux, ~110 ms with four stacks; and on the stacks channel, which
# every header waited on, every header drew for every change, some
# twice. tmux is counted on the server's PATH alone, each call recorded
# with its commands, in two stacks, each in a window of its own, for a
# title changed in the first, then for a switch in it: the first
# header's calls, those of them that read and wait in one, and the
# second header's calls.
calls=$(
  PATH=@tmux@/bin:$PATH
  fresh
  mkdir "$HOME/count"
  {
    printf '#!%s\n' "$(command -v sh)"
    printf 'echo "$*" >>%s\n' "$HOME/calls"
    printf 'exec %s "$@"\n' "$(command -v tmux)"
  } >"$HOME/count/tmux"
  chmod +x "$HOME/count/tmux"
  tmux start-server \; set -g default-shell "$(command -v sh)" \; \
    set-environment -g PATH "$HOME/count:$PATH" \; new-session -d -s 1 -n a \; new-window -d -t =1: -n b
  header() { tmux list-panes -t "=1:$1" -F '#{?@stack_members,#{pane_id},}' | grep .; }
  high() { tmux list-panes -t "=1:$1" -F '#{?@stack_members,#{pane_height},}' | grep .; }
  for w in a b; do
    tmux run-shell "tmux-tools stack toggle $(tmux display -p -t "=1:$w" '#{pane_id}') ''"
    for _ in $(seq 50); do
      [ "$(high "$w")" = 2 ] && break
      sleep 0.1
    done
  done
  sleep 1
  a=$(header a) b=$(header b)
  counted() {
    for _ in $(seq 50); do
      [ -s "$HOME/calls" ] && break
      sleep 0.1
    done
    sleep 1
    printf '%s %s %s\n' "$(grep -c -- "-t $a " "$HOME/calls")" \
      "$(grep -c "list-panes .* wait-for -E @stack$a\$" "$HOME/calls")" "$(grep -c -- "-t $b " "$HOME/calls")"
  }
  : >"$HOME/calls"
  tmux select-pane -t "$(tmux display -p -t =1:a '#{pane_id}')" -T renamed
  counted
  : >"$HOME/calls"
  open=$(tmux display -p -t =1:a '#{pane_id}')
  tmux set -Fw -t "$open" @stack_to '#{E:@stack_next}' \; run-shell -t "$open" -C '#{E:@stack_go}'
  counted
  tmux kill-server
) || true
calls=$(printf '%s\n' "$calls" | tr '\n' ';')
if [ "$calls" = '1 1 0;1 1 0;' ]; then
  ok "a stack's header draws again with one tmux call, which reads the stack and starts its wait for the next change, and no step, once for a change to its stack and not for one to another's"
else
  fail "a stack's header's tmux calls, those that read and waited in one, and the other stack's header's calls, for a title changed in the first stack, then for a switch in it, were '$calls', expected '1 1 0;1 1 0;'"
fi

# Alt+Shift+Z stacks a column and unstacks it in two tmux calls each,
# one that reads every pane (the step's look) and one that changes them,
# and starts no awk or sort; M-h opens a pane into a stack, or makes
# one from a lone pane, in three, the one between making the new
# pane. Alt+Shift+Z made 11 calls to stack a column of three, ~51 ms
# with typed keys held back, and 16 to unstack it, ~78 ms, and M-h
# six into a stack, ~35 ms, at ~5 ms a call. Only the step's own
# calls are counted, by a tmux on the server's PATH that records a
# call while STEP is set, as the step's run-shell sets it and the
# header, which the server starts, doesn't see. Each line shows how
# many calls the step made, then the window's panes, H for a header,
# O for the open pane and P for another: Alt+Shift+Z on the middle of
# a column of three, M-h in the stack it makes, Alt+Shift+Z again,
# then M-h on a lone pane in a window of its own.
steps=$(
  PATH=@tmux@/bin:$PATH
  fresh
  mkdir "$HOME/steps"
  # shellcheck disable=SC2016 # for the stand-in to expand
  {
    printf '#!%s\n' "$(command -v sh)"
    printf '[ -z "$STEP" ] || echo "$1" >>%s\n' "$HOME/step-calls"
    printf 'exec %s "$@"\n' "$(command -v tmux)"
  } >"$HOME/steps/tmux"
  chmod +x "$HOME/steps/tmux"
  tmux start-server \; set -g default-shell "$(command -v sh)" \; \
    set-environment -g PATH "$HOME/steps:$PATH" \; new-session -d -s 1 -n w -x 80 -y 30 \; \
    split-window -t =1:w \; split-window -t =1:w \; select-pane -t =1:w.2 \; new-window -d -t =1: -n l
  st() { tmux list-panes -t "=1:$1" -F '#{?@stack_members,H,#{?@stack_head,O,P}}' | paste -sd, -; }
  # step <step> <window> <panes>: the step on the window's active
  # pane, then once the window's panes are <panes>, or after 5 s.
  step() {
    : >"$HOME/step-calls"
    tmux run-shell "STEP=1 tmux-tools stack $1 $(tmux display -p -t "=1:$2" '#{pane_id}') ''"
    for _ in $(seq 50); do
      [ "$(st "$2")" = "$3" ] && break
      sleep 0.1
    done
    printf '%s %s\n' "$(wc -l <"$HOME/step-calls")" "$(st "$2")"
  }
  step toggle w H,O
  step below w H,O
  step toggle w P,P,P,P
  step below l H,O
  tmux kill-server
) || true
steps=$(printf '%s\n' "$steps" | tr '\n' ';')
if [ "$steps" = '2 H,O;3 H,O;2 P,P,P,P;3 H,O;' ]; then
  ok "Alt+Shift+Z stacks a column of three and unstacks it in two tmux calls each, and M-h opens a pane into a stack, or makes one from a lone pane, in three"
else
  fail "Alt+Shift+Z on the middle pane of a column of three, M-h in its stack, Alt+Shift+Z again, then M-h on a lone pane, made tmux calls and left panes as '$steps', expected '2 H,O;3 H,O;2 P,P,P,P;3 H,O;'"
fi

# A stack's header runs the build its step ran: Alt+Shift+Z's step,
# tmux-tools stack toggle, starts it as tmux-tools stack header, by the
# path the step runs from, so that a stack's steps and its header are
# one build. tmux names a pane's program by its argv[0] on Linux and by
# the file it runs on macOS: tmux-tools either way.
engine=$(
  PATH=@tmux@/bin:$PATH
  fresh
  tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w
  tmux run-shell "tmux-tools stack toggle $(tmux display -p -t =1:w '#{pane_id}') ''"
  header() { tmux list-panes -t =1:w -F '#{?@stack_members,#{pane_current_command},}' | grep .; }
  for _ in $(seq 50); do
    [ "$(header)" = tmux-tools ] && break
    sleep 0.1
  done
  header
  tmux kill-server
) || true
if [ "$engine" = tmux-tools ]; then
  ok "a stack's header runs tmux-tools, the build its step ran"
else
  fail "the header of a stack Alt+Shift+Z's step made ran '$engine', expected tmux-tools"
fi

# A header waits on an event of its own, one wait at a time, and none
# stays behind once its stack has ended. The waiters on the header's
# event while its stack is up, then once the stack ended as its folded
# pane was killed: the header stops in the sync that ends it, which it
# runs having given up its wait, the call it kills for it.
waits=$(
  PATH=@tmux@/bin:$PATH
  fresh
  tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w
  toggle() { tmux run-shell "tmux-tools stack toggle $(tmux display -p -t =1:w '#{pane_id}') ''"; }
  waiting() { tmux wait-for -E -l "@stack$h" | wc -l | tr -d ' '; }
  toggle
  h=
  for _ in $(seq 50); do
    h=$(tmux list-panes -t =1:w -F '#{?@stack_members,#{pane_id},}' | grep .)
    [ "$h" ] && [ "$(waiting)" = 1 ] && break
    sleep 0.1
  done
  waiting
  tmux kill-pane -t "$(tmux list-panes -s -t =stacks -F '#{pane_id}')"
  for _ in $(seq 50); do
    # shellcheck disable=SC2143 # grep -q could cut tmux off, which pipefail would count
    [ -z "$(tmux list-panes -t =1:w -F '#{?@stack_members,#{pane_id},}' | grep .)" ] && break
    sleep 0.1
  done
  for _ in $(seq 20); do
    [ "$(waiting)" = 0 ] && break
    sleep 0.1
  done
  waiting
  tmux kill-server
) || true
waits=$(printf '%s\n' "$waits" | tr '\n' ';')
if [ "$waits" = '1;0;' ]; then
  ok "a stack's header waits on an event of its own, one wait at a time, and none stays behind once its stack has ended"
else
  fail "the waiters on a stack's header's event while the stack was up, then once its folded pane was killed and the stack ended, were '$waits', expected '1;0;'"
fi

# A header that a step took down (dissolve, unstack) gives nothing back
# as it ends: the step put the stack's panes back itself. The
# release, which the header's process runs as it ends, comes after
# that step, so spreading the window out then undid what came since: a
# stack down to one pane split twice right after went from 8,3,3 rows
# to 5,5,4, as on a GitHub runner. Here release runs as the header's
# process runs it, for a header that is gone, with nothing folded,
# after two splits; the panes keep their heights.
released=$(
  PATH=@tmux@/bin:$PATH
  fresh
  tmux start-server \; set -g default-shell "$(command -v sh)" \; \
    new-session -d -s 1 -n w -x 50 -y 16 \; split-window -t =1:w \; split-window -t =1:w
  heights() { tmux list-panes -t =1:w -F '#{pane_height}' | paste -sd, -; }
  heights
  tmux run-shell "tmux-tools stack release %999 $(tmux display -p -t =1:w '#{pane_id}')"
  heights
  tmux kill-server
) || true
released=$(printf '%s\n' "$released" | tr '\n' ';')
if [ "$released" = '8,3,3;8,3,3;' ]; then
  ok "a header that a step took down leaves the window as it is when it ends: the panes split since keep their heights"
else
  fail "a window's pane heights after two splits, then after the release step for a header that is gone with nothing folded, are '$released', expected '8,3,3;8,3,3;'"
fi

# A Claude working in a stack's folded pane, away in the stacks
# session, keeps its window's * (@claude_working), which the header
# gives it in @stack_working, and loses it once idle; for as long, the
# header marks the pane's title with a * of its own, in the session's
# colour (session 1's, the first of @colors): marked, or plain once
# idle. The stand-in claude runs as in the working-mark test below;
# tmux-tools stack stacks its pane as Alt+Shift+Z does, from run-shell.
folded=$(
  PATH=@tmux@/bin:$PATH
  fresh
  cp @bash@/bin/bash "$HOME/.claude-wrapped"
  tmux start-server \; set -g default-shell "$(command -v sh)" \; \
    new-session -d -s 1 -n w "exec -a claude $HOME/.claude-wrapped -c 'tmux wait-for -S up; sleep 60; :'"
  timeout 10 tmux wait-for up
  until_() {
    want=$1
    shift
    for _ in $(seq 50); do
      [ "$("$@")" = "$want" ] && break
      sleep 0.1
    done
    "$@"
  }
  esc=$(printf '\033')
  # shellcheck disable=SC2329 # until_ runs it
  mark() {
    h=$(tmux list-panes -t =1:w -F '#{?@stack_members,#{pane_id},}' | grep .)
    l=$(tmux -u capture-pane -e -p -t "$h" | grep Docs)
    case $l in
      *"Docs${esc}[38;2;144;183;255m* "*) echo marked ;;
      *"Docs "*) echo plain ;;
      *) printf '%s\n' "$l" | sed "s/$esc/^[/g" ;;
    esac
  }
  claude=$(tmux display -p -t =1:w '#{pane_id}')
  tmux run-shell "tmux-tools stack toggle $claude ''"
  until_ stacks tmux display -p -t "$claude" '#{session_name}'
  tmux -u select-pane -t "$claude" -T '◐ Docs'
  until_ '*' tmux display -p -t =1:w '#{E:@claude_working}'
  until_ marked mark
  tmux -u select-pane -t "$claude" -T '✳ Docs'
  until_ "" tmux display -p -t =1:w '#{E:@claude_working}'
  until_ plain mark
  tmux kill-server
) || true
folded=$(printf '%s\n' "$folded" | tr '\n' ';')
if [ "$folded" = "stacks;*;marked;;plain;" ]; then
  ok "a Claude working in a stack's folded pane keeps its window's working mark, and its title in the header gets a * in the session's colour, both gone once it is idle"
else
  fail "a stacked claude folded, then working, then idle, left '$folded', expected 'stacks;*;marked;;plain;' (the window's mark, idle, is the empty one)"
fi

# Ctrl+Tab folding away a Claude that works in a stack's open pane
# keeps its window's * through the switch: the switch gives the
# header's @stack_working the pane's * in its own call (@stack_go),
# which the header gave only once awake, ~40 ms later, the window list
# drawn without the * in between, so the bar blinked. The * is read in
# the call that runs Ctrl+Tab's commands, before any header can set an
# option, then once the header has drawn. The stand-in claude runs as
# in the test above, stacked as Alt+Shift+Z stacks a lone pane: it
# folds under a new pane, which Ctrl+Tab's commands then fold for it.
carried=$(
  PATH=@tmux@/bin:$PATH
  fresh
  cp @bash@/bin/bash "$HOME/.claude-wrapped"
  tmux start-server \; set -g default-shell "$(command -v sh)" \; \
    new-session -d -s 1 -n w "exec -a claude $HOME/.claude-wrapped -c 'tmux wait-for -S up; sleep 60; :'"
  timeout 10 tmux wait-for up
  until_() {
    want=$1
    shift
    for _ in $(seq 50); do
      [ "$("$@")" = "$want" ] && break
      sleep 0.1
    done
    "$@"
  }
  claude=$(tmux display -p -t =1:w '#{pane_id}')
  tmux run-shell "tmux-tools stack toggle $claude ''"
  until_ stacks tmux display -p -t "$claude" '#{session_name}' >/dev/null
  tmux set -Fw -t =1:w @stack_to '#{E:@stack_next}' \; run-shell -t =1:w -C '#{E:@stack_go}'
  until_ 1 tmux display -p -t "$claude" '#{session_name}' >/dev/null
  tmux -u select-pane -t "$claude" -T '◐ Docs'
  head=$(tmux list-panes -t =1:w -F '#{?@stack_members,#{pane_id},}' | grep .)
  # Open and working, the claude marks its window itself; nothing
  # folded works.
  until_ "" tmux display -p -t "$head" '#{@stack_working}'
  tmux set -Fw -t =1:w @stack_to '#{E:@stack_next}' \; run-shell -t "$claude" -C '#{E:@stack_go}' \; \
    display -p -t "$claude" '#{session_name}' \; display -p -t =1:w '#{E:@claude_working}'
  until_ 1 tmux display -p -t "$head" '#{@stack_working}'
  tmux display -p -t =1:w '#{E:@claude_working}'
  tmux kill-server
) || true
carried=$(printf '%s\n' "$carried" | tr '\n' ';')
if [ "$carried" = ";stacks;*;1;*;" ]; then
  ok "Ctrl+Tab folding away a Claude that works in a stack's open pane keeps its window's working mark through the switch"
else
  fail "Ctrl+Tab's commands folding a working claude away left '$carried', expected ';stacks;*;1;*;' (nothing folded working, then the claude folded, its window's mark in the switch's own call, the header's @stack_working, and the mark once the header drew)"
fi

# The session keys leave the stacks session out, as it has no number
# (tmux.conf, @session_next): with a stack's pane folded into it,
# C-M-Enter in a lone session moves its window nowhere, rather than
# into stacks. The key is pressed through an attached client, as in the
# tests above.
apart=$(
  PATH=@tmux@/bin:$PATH
  fresh
  tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w \; \
    split-window -t =1:w \; set-hook -g client-attached 'wait-for -S attached'
  @plainTmux@/bin/tmux -L outer -f /dev/null new-session -d 'env -u TMUX tmux attach -t =1'
  timeout 10 tmux wait-for attached
  client=$(tmux list-clients -F '#{client_name}')
  tmux send-keys -K -c "$client" M-Z
  for _ in $(seq 50); do
    tmux has-session -t =stacks 2>/dev/null && break
    sleep 0.1
  done
  tmux send-keys -K -c "$client" C-M-Enter
  tmux list-windows -t =1 -F '#W' | paste -sd' ' -
  @plainTmux@/bin/tmux -L outer kill-server
  tmux kill-server
) || true
if [ "$apart" = "w" ]; then
  ok "the session keys leave the session of folded panes out: C-M-Enter in a lone session moves its window nowhere"
else
  fail "C-M-Enter in a lone session with a stack's pane folded left its windows '$apart', expected 'w' (do the session formats count the stacks session?)"
fi

# Ctrl+Tab and Ctrl+Shift+Tab go to the next and previous pane of the
# window, around from the last to the first and back, and the client
# stays in the window. They are typed as Alacritty sends them, CSI-u
# Tab with Ctrl and with Ctrl+Shift, which tmux names C-Tab and C-BTab,
# into a client attached in a pane of a config-less tmux server, as the
# drags above are. Each line is the window and pane the client is on.
panes=$(
  PATH=@tmux@/bin:$PATH
  fresh
  tmux new-session -d -s 1 sleep 60 \; split-window -t =1: sleep 60 \; \
    split-window -t =1: sleep 60 \; new-window -d -t =1: sleep 60 \; \
    select-pane -t =1:1.1 \; set-hook -g client-attached 'wait-for -S attached'
  @plainTmux@/bin/tmux -L outer -f /dev/null new-session -d 'env -u TMUX tmux attach -t =1'
  timeout 10 tmux wait-for attached
  # press <bytes> <want>: type the bytes into the client, and wait up
  # to 5 s for it to be on <want>.
  press() {
    # shellcheck disable=SC2046 # a byte per argument
    @plainTmux@/bin/tmux -L outer send-keys -H $(printf '%b' "$1" | od -An -tx1)
    for _ in $(seq 50); do
      [ "$(tmux display -p -t =1: '#I.#P')" = "$2" ] && break
      sleep 0.1
    done
    tmux display -p -t =1: '#I.#P'
  }
  press '\033[9;5u' 1.2
  press '\033[9;5u' 1.3
  press '\033[9;5u' 1.1
  press '\033[9;6u' 1.3
  @plainTmux@/bin/tmux -L outer kill-server
  tmux kill-server
) || true
panes=$(printf '%s\n' "$panes" | tr '\n' ' ')
if [ "$panes" = "1.2 1.3 1.1 1.3 " ]; then
  ok "Ctrl+Tab and Ctrl+Shift+Tab, as Alacritty sends them, go to the next and previous pane, around the window's panes, and stay in the window"
else
  fail "Ctrl+Tab three times, then Ctrl+Shift+Tab, from pane 1 of 3 in window 1 of 2, left the client on '$panes', expected '1.2 1.3 1.1 1.3 '"
fi

# Through stacks too, switching needs no lock of the steps: tmux opens the
# pane alone (@stack_go), and a header's sync takes the lock only to
# change its stack, so neither the switch nor the headers' redraw
# waits on a step, or on another stack's header, holding it. The
# window has a pane, p, then two columns stacked, x with x2 open and y
# with y2 open, its panes shells named by their titles. The steps'
# lock is held, and the keys are pressed and the clicks typed through
# an attached client. Each press has 2 s to reach its pane, where
# waiting on the lock takes 5: Ctrl+Tab five times goes through x, x2,
# y, y2 and round to p, Ctrl+Shift+Tab twice back to y2, then y. Then
# the two headers' lines, as each draws them: x2 open under x, and y
# open under y2. A click on the first stack's first line opens x, and
# M-w closes x and opens x2, the next pane, and ends that stack, left
# with one pane: x2 stays in the window, beside p and the second
# stack's header and open pane, before the lock is let go.
through=$(
  PATH=@tmux@/bin:$PATH
  fresh
  tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w \; \
    resize-window -t =1: -x 90 -y 20 \; set-hook -g client-attached 'wait-for -S attached'
  @plainTmux@/bin/tmux -L outer -f /dev/null new-session -d -x 90 -y 26 'env -u TMUX tmux -u attach -t =1'
  timeout 10 tmux wait-for attached
  client=$(tmux list-clients -F '#{client_name}')
  step() { tmux run-shell "tmux-tools stack $*"; }
  name() { tmux select-pane -t "$(tmux display -p -t =1:w '#{pane_id}')" -T "$1"; }
  focused() { tmux display -p -t =1:w '#{pane_title}'; }
  p=$(tmux display -p -t =1:w '#{pane_id}')
  name p
  x=$(tmux split-window -h -t "$p" -P -F '#{pane_id}')
  name x
  y=$(tmux split-window -h -t "$x" -P -F '#{pane_id}')
  name y
  step below "$x"
  name x2
  step below "$y"
  name y2
  lines() {
    for h in $(tmux list-panes -t =1:w -F '#{?@stack_members,#{pane_id},}'); do
      tmux -u capture-pane -p -t "$h" | sed 's/─/-/g' | cut -c1-10 | paste -sd'|' -
    done | paste -sd' ' -
  }
  # Both headers drawn before the lock is held: a header comes in a
  # line high, as high as its stack only once its step is done, and a
  # first sync that reads it a line high takes the lock to fix it.
  # Held, the lock would keep that header blank for the 5 s a step
  # waits on it, where a step lets it go at once.
  for _ in $(seq 50); do
    [ "$(lines)" = ' 1 x| 2 x2  1 y| 2 y2' ] && break
    sleep 0.1
  done
  tmux select-pane -t "$p"
  # The lock held as a step holds it, on fd 9 of the file next to the
  # server's socket, by a process of the test's own until it is
  # killed; the test goes on once a try finds the lock taken.
  lockfile=$(tmux display -p '#{socket_path}').stack.lock
  (
    exec 9>>"$lockfile"
    flock 9
    exec sleep 60
  ) &
  holder=$!
  for _ in $(seq 50); do
    flock -n "$lockfile" true || break
    sleep 0.1
  done
  for key in C-Tab C-Tab C-Tab C-Tab C-Tab C-BTab C-BTab; do
    was=$(focused)
    tmux send-keys -K -c "$client" "$key"
    for _ in $(seq 20); do
      [ "$(focused)" != "$was" ] && break
      sleep 0.1
    done
    focused
  done
  want=' 1 x| 2 x2  2 y2| 1 y'
  for _ in $(seq 20); do
    [ "$(lines)" = "$want" ] && break
    sleep 0.1
  done
  lines
  # The header's first line is the window's first, under the bar's
  # two, and x is on it.
  # shellcheck disable=SC2046 # a byte per argument
  ev() { @plainTmux@/bin/tmux -L outer send-keys -H $(printf '\033[<%s;%s;%s%s' "$@" | od -An -tx1); }
  left=$(tmux display -p -t "$(tmux list-panes -t =1:w -F '#{?@stack_members,#{pane_id},}' | grep . | head -1)" '#{pane_left}')
  was=$(focused)
  ev 0 $((left + 3)) 3 M
  ev 0 $((left + 3)) 3 m
  for _ in $(seq 20); do
    [ "$(focused)" != "$was" ] && break
    sleep 0.1
  done
  focused
  was=$(focused)
  tmux send-keys -K -c "$client" M-w
  for _ in $(seq 20); do
    [ "$(focused)" != "$was" ] && break
    sleep 0.1
  done
  focused
  panes() { tmux list-panes -t =1:w -F '#{?@stack_members,H,#{pane_title}}' | paste -sd' ' -; }
  for _ in $(seq 20); do
    [ "$(panes)" = 'p x2 H y' ] && break
    sleep 0.1
  done
  panes
  kill "$holder"
  @plainTmux@/bin/tmux -L outer kill-server
  tmux kill-server
) || true
through=$(printf '%s\n' "$through" | tr '\n' ';')
expected='x;x2;y;y2;p;y2;y; 1 x| 2 x2  2 y2| 1 y;x;x2;p x2 H y;'
if [ "$through" = "$expected" ]; then
  ok "Ctrl+Tab and Ctrl+Shift+Tab go through a pane and two stacks, a click on a title opens its pane and M-w closes the open one, and ends a stack left with one pane, each at once with the steps' lock held; the headers redraw without it"
else
  fail "Ctrl+Tab five times, then Ctrl+Shift+Tab twice, from a pane beside two stacks with the steps' lock held, the headers' lines, a click on the first stack's first title, M-w, then the window's panes, left '$through', expected '$expected'"
fi

# The stack's steps take turns on their lock, and a holder that dies
# without letting go leaves it to them at once. A process of the
# test's own holds it, as in the test above, and M-h's step runs from
# run-shell -b on each of two lone panes side by side, each to make a
# stack with a new pane below it: neither goes on while the lock is
# held. Then the holder is killed with SIGKILL, so it can't let go,
# and both go on within 3 s, where a step waits 5 s on the lock before
# it goes on without it, and one at a time: the second finds the
# stacks session the first made, where two at once would each make it
# and one fail, its pane left alone. Two steps could do that when the
# lock was a directory and both found its holder gone. Each line shows
# the window's panes, H for a header, O for a stack's open pane and P
# for another, then how many panes wait in the stacks session.
turns=$(
  PATH=@tmux@/bin:$PATH
  fresh
  tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w -x 80 -y 30
  x=$(tmux display -p -t =1:w '#{pane_id}')
  y=$(tmux split-window -h -t "$x" -P -F '#{pane_id}')
  st() {
    printf '%s|%s\n' \
      "$(tmux list-panes -t =1:w -F '#{?@stack_members,H,#{?@stack_head,O,P}}' | paste -sd, -)" \
      "$(tmux list-panes -s -t =stacks -F x 2>/dev/null | wc -l)"
  }
  lockfile=$(tmux display -p '#{socket_path}').stack.lock
  (
    exec 9>>"$lockfile"
    flock 9
    exec sleep 60
  ) &
  holder=$!
  for _ in $(seq 50); do
    flock -n "$lockfile" true || break
    sleep 0.1
  done
  for pane in "$x" "$y"; do
    tmux run-shell -b "tmux-tools stack below $pane"
  done
  sleep 1
  st
  kill -9 "$holder"
  for _ in $(seq 30); do
    [ "$(st)" = 'H,O,H,O|2' ] && break
    sleep 0.1
  done
  st
  tmux kill-server
) || true
turns=$(printf '%s\n' "$turns" | tr '\n' ';')
if [ "$turns" = 'P,P|0;H,O,H,O|2;' ]; then
  ok "the stack's steps wait on their lock while it is held, and once its holder dies without letting go they go on at once, one at a time"
else
  fail "M-h's step on two lone panes side by side, with the steps' lock held for a second, then its holder killed, left '$turns', expected 'P,P|0;' then, within 3 s, 'H,O,H,O|2;'"
fi

# A switch resizes no pane: the folded pane's window takes the open
# pane's size first (@stack_go), and swap-pane trades the two panes'
# sizes, so neither program gets a SIGWINCH. Each pane counts its
# SIGWINCHes in one file, in a stack of four that M-h made. Ctrl+Tab
# goes round the stack as its binding runs @stack_go: the first time
# round, the first two folded panes, which wait at the size the open
# pane had as each folded, under a header two and then three lines
# high, are each resized once as they open; the third, folded at the
# open pane's size, isn't, nor is any pane the next time round (when
# break-pane folded them, all three waited at the window's full size
# and each was resized as it opened). The window's own window-size
# stays unset: resize-window only ever sizes a window of the stacks
# session. The window then grows, as when the terminal does: each
# folded pane is resized once more the first time it opens, and no
# pane the time after.
resized=$(
  PATH=@tmux@/bin:$PATH
  fresh
  w=$HOME/winch
  pane="sh -c 'trap \"echo >>$w\" WINCH; while :; do sleep 0.05; done'"
  tmux start-server \; set -g default-shell "$(command -v sh)" \; set -g default-command "$pane" \; \
    new-session -d -s 1 -n w -x 80 -y 30 "$pane"
  step() { tmux run-shell "tmux-tools stack $*"; }
  step below "$(tmux display -p -t =1:w '#{pane_id}')"
  step below "$(tmux display -p -t =1:w '#{pane_id}')"
  step below "$(tmux display -p -t =1:w '#{pane_id}')"
  sleep 1
  switch() {
    : >"$w"
    cur=$(tmux display -p -t =1:w '#{pane_id}')
    tmux set -Fw -t "$cur" @stack_to '#{E:@stack_next}' \; run-shell -t "$cur" -C '#{E:@stack_go}'
    sleep 0.5
    wc -l <"$w" | tr -d ' '
  }
  round() { printf '%s %s %s %s\n' "$(switch)" "$(switch)" "$(switch)" "$(switch)"; }
  round
  round
  echo "window-size:[$(tmux show -wv -t =1:w window-size)]"
  tmux resize-window -t =1:w -x 100 -y 34
  sleep 0.5
  round
  round
  tmux kill-server
) || true
resized=$(printf '%s\n' "$resized" | tr '\n' ';')
expected='1 1 0 0;0 0 0 0;window-size:[];1 1 1 0;0 0 0 0;'
if [ "$resized" = "$expected" ]; then
  ok "a switch resizes no pane but the one opening, once, the first time after the open pane's size changed, and never the window's own size"
else
  fail "the SIGWINCHes of each switch round a stack of four, twice, the window's window-size, then twice round again after the window grew, are '$resized', expected '$expected'"
fi

# M-W and M-w in a stack of four, a, b, c and d, with b open, each as
# its binding runs @stack_close and right after the one before,
# without waiting for the header's sync: M-W opens a, the pane before
# b; M-W from a, the first, opens the pane after it, c, as b is out of
# the stack at once; M-w opens d and ends the stack, left with one pane:
# d is alone in the window, and the stacks session gone, once its call
# returns, with nothing to wait for.
closed=$(
  PATH=@tmux@/bin:$PATH
  fresh
  tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w -x 80 -y 30
  step() { tmux run-shell "tmux-tools stack $*"; }
  cur() { tmux display -p -t =1:w '#{pane_id}'; }
  name() { tmux select-pane -t "$(cur)" -T "$1"; }
  name a
  step below "$(cur)"
  name b
  b=$(cur)
  step below "$b"
  name c
  step below "$(cur)"
  name d
  sleep 1
  tmux set -Fw -t "$(cur)" @stack_to "$b" \; run-shell -t "$(cur)" -C '#{E:@stack_go}'
  sleep 0.5
  key() { tmux set -Fw -t "$(cur)" @stack_to "#{E:@stack_shut_$1}" \; run-shell -t "$(cur)" -C '#{E:@stack_close}'; }
  for k in prev prev next; do
    key "$k"
    tmux display -p -t =1:w '#{pane_title}'
  done
  tmux list-panes -t =1:w -F '#{?@stack_members,H,#{pane_title}}#{?@stack_head,+,}' | paste -sd' ' -
  tmux list-sessions -F '#S' | paste -sd' ' -
  tmux kill-server
) || true
closed=$(printf '%s\n' "$closed" | tr '\n' ';')
if [ "$closed" = 'a;c;d;d;1;' ]; then
  ok "M-W and M-w in a stack open the pane before or after the open one, the other way from the first or the last, one right after the other, and end a stack left with one pane in the call that closes the other"
else
  fail "M-W from the second of four, then M-W, then M-w, each right after the other, the window's panes, then the sessions, left '$closed', expected 'a;c;d;d;1;'"
fi

# A stack's open pane that closes gives way to the next one in the redraw
# that drops it: on its own (@stack_mend), as when Ctrl+C twice closes the
# claude leader cl stacked under the shell, and by M-w (@stack_close). Four
# panes stack, a to d, each full of its letter, b open, and three close on
# their own: b's program exits, and c opens; c's fails, which keeps c there
# (remain-on-exit failed-key, as claude.bash sets it) until a key, and d
# opens; d's exits, and a opens, the stack's last, which ends it. Then e and
# f stack under a, and M-w closes f, which opens e, then e, which ends that
# stack. What the client draws each time is recorded, then played back into
# a pane of its size an update at a time, each shown by the first characters
# of its lines under the bar, with how many in a row start with each, once
# for updates alike: t for the header's titles, - for the border under them,
# P for "Pane is dead", _ for an empty line. The header's sync brought the
# stack in line before, and the client drew what came first: with a pane
# closed on its own, the header as high as the window, t4_12, then the next
# pane in its lower half, with tmux's error over the bar, so that the window
# went blank for 60 to 90 ms; with M-w, the next pane under a header a line
# too high, t3-1e12, or one that had yet to go, t2-1a13, for 50 to 80 ms
# before it jumped up. Then the window's panes, as in the tests above, how
# many wait in the stacks session, pane-border-indicators, and how many
# times tmux said it can't find a pane.
gone=$(
  PATH=@tmux@/bin:$PATH
  fresh
  term() { @plainTmux@/bin/tmux -L outer "$@"; }
  # A command that fills its pane with <letter>, its last line too, then
  # waits for the test to end it.
  # shellcheck disable=SC2016 # for the pane's shell to expand
  full() { printf 'for _ in $(seq 40); do echo %s; done; printf %s; tmux wait-for end-%s; ' "$1" "$1" "$1"; }
  tmux start-server \; set -g default-shell "$(command -v sh)" \; \
    new-session -d -s 1 -n w "$(full a)" \; set-hook -g client-attached 'wait-for -S attached'
  term -f /dev/null new-session -d -x 50 -y 18 'env -u TMUX tmux -u -T sync attach -t =1'
  timeout 10 tmux wait-for attached
  client=$(tmux list-clients -F '#{client_name}')
  cur() { tmux display -p -t =1:w '#{pane_id}'; }
  until_() {
    want=$1
    shift
    for _ in $(seq 50); do
      [ "$("$@")" = "$want" ] && break
      sleep 0.1
    done
    "$@"
  }
  # The start of the client's last line.
  # shellcheck disable=SC2329 # until_ runs it
  last() { term capture-pane -p -t :0 | tail -n 1 | cut -c1; }
  # A pane under the open one with <command>, once the client shows <letter>
  # on its last line.
  below() {
    tmux-stack below "$(cur)" "$HOME" "$2"
    until_ "$1" last >/dev/null
  }
  # The pane that plays the recordings. It says it has read what it was
  # given by its title, which comes after.
  tty=$(term new-window -d -n play -P -F '#{pane_tty}' "stty raw -echo; printf '\033]2;ready\007'; exec sleep 60")
  played() {
    for _ in $(seq 500); do
      [ "$(term display -p -t :play '#{pane_title}')" = "$1" ] && break
      sleep 0.01
    done
  }
  played ready
  screen() {
    term -u capture-pane -p -t :play | tail -n +3 | sed 's/^─.*/-/; s/^ .*/t/; s/^$/_/' | cut -c1 | uniq -c | awk '{ printf "%s%d", $2, $1 }'
    echo
  }
  # record <name>: what the client draws from here on, from a whole redraw.
  record() {
    sleep 0.5
    mkdir "$HOME/$1"
    term pipe-pane -t :0 "cat >'$HOME/$1.drawn'"
    tmux refresh-client -t "$client"
  }
  # play <name>: the screens the recording shows, once it is stopped. It is
  # cut after each synchronized update, which -T sync has the client wrap
  # every redraw in. The first ones can come before the redraw record asks
  # for, and leave the pane, cleared here, empty.
  play() {
    sleep 0.5
    term pipe-pane -t :0
    awk -v RS='\033[[][?]2026l' -v to="$HOME/$1/" '{ f = to sprintf("%04d", NR); printf "%s%s", $0, RT >f; close(f) }' "$HOME/$1.drawn"
    printf '\033c' >"$tty"
    for update in "$HOME/$1"/*; do
      {
        cat "$update"
        printf '\033]2;%s\007' "$update"
      } >"$tty"
      played "$update"
      screen
    done | uniq | sed '1{/^_[0-9]*$/d;}' | paste -sd' ' -
  }
  until_ a last >/dev/null
  below b "$(full b)"
  b=$(cur)
  # shellcheck disable=SC2016 # for the pane's shell to expand
  below c "$(printf 'tmux set -p -t "$TMUX_PANE" remain-on-exit failed-key; %s exit 3' "$(full c)")"
  below d "$(full d)"
  tmux set -Fw -t "$(cur)" @stack_to "$b" \; run-shell -t "$(cur)" -C '#{E:@stack_go}'
  until_ b last >/dev/null
  record own
  tmux wait-for -S end-b
  until_ c last >/dev/null
  tmux wait-for -S end-c
  until_ P last >/dev/null
  tmux send-keys -K -c "$client" x
  until_ d last >/dev/null
  tmux wait-for -S end-d
  until_ a last >/dev/null
  play own
  below e "$(full e)"
  below f "$(full f)"
  record keys
  tmux send-keys -K -c "$client" M-w
  until_ e last >/dev/null
  tmux send-keys -K -c "$client" M-w
  until_ a last >/dev/null
  play keys
  printf '%s|%s|%s\n' \
    "$(tmux list-panes -t =1:w -F '#{?@stack_members,H,#{?@stack_head,O,P}}#{pane_height}#{?pane_active,*,}' | paste -sd, -)" \
    "$(tmux list-panes -s -t =stacks -F x 2>/dev/null | wc -l | tr -d ' ')" "$(tmux show -wqv -t =1:w pane-border-indicators)"
  tmux show-messages | grep -c 'find pane' || :
  term kill-server
  tmux kill-server
) || true
gone=$(printf '%s\n' "$gone" | tr '\n' ';')
expected='t4-1b11 t3-1c12 t3-1c11P1 t2-1d13 a16;t3-1f12 t2-1e13 a16;P16*|0|;0;'
if [ "$gone" = "$expected" ]; then
  ok "a stack's open pane that closes, on its own, as its program exits or as a key closes one kept open on a failure, or by M-w, gives way to the next pane, or to the stack's last alone in the window, in the redraw that drops it, the header as high as its stack then, with no error over the bar"
else
  fail "a client that saw the open pane of a stack of four exit, then the next fail and a key close it, then the last exit, and M-w close the panes of a stack of three, drew '$gone', expected '$expected' (each update's lines, then the window's panes, the folded ones, pane-border-indicators and tmux's errors)"
fi

# A pane's title in a stack (@stack_title_format, which the header
# draws): the pane's own title, or its folder while the title is still
# tmux's own, the host name; the program's name goes first unless it
# is the shell, whose title is its prompt (.zshrc sets it). Two shells
# and two other programs, each with a title and without. The program
# is sleep, which macOS names after the file run, coreutils: its name
# is read from tmux, and shown as <program>.
titles=$(
  PATH=@tmux@/bin:$PATH
  fresh
  mkdir "$HOME/proj"
  # shellcheck disable=SC2088 # a title, not a path
  tmux start-server \; set -g default-shell "$(command -v sh)" \; \
    new-session -d -s 1 -c "$HOME/proj" \; split-window -t =1: -c "$HOME/proj" \; \
    split-window -t =1: -c "$HOME/proj" sleep 60 \; split-window -t =1: -c "$HOME/proj" sleep 60 \; \
    select-pane -t =1:.1 -T '#{host}' \; select-pane -t =1:.2 -T '~/proj main' \; \
    select-pane -t =1:.3 -T '#{host}' \; select-pane -t =1:.4 -T 'Docs' \; select-pane -t =1:.1
  program=$(tmux display -p -t =1:.3 '#{pane_current_command}')
  for p in 1 2 3 4; do
    tmux display -p -t "=1:.$p" '#{E:@stack_title_format}'
  done | sed -e "s/ $program / <program> /" | paste -sd'|' -
  tmux kill-server
) || true
if [ "$titles" = " proj | ~/proj main | <program> proj | <program> Docs " ]; then
  ok "a stacked pane's title is its own, the prompt for a shell, after the program's name for another program, or its folder while it has none"
else
  fail "the titles of a shell with no title and one titled with its prompt, then a program with no title and one with its own, are '$titles', expected ' proj | ~/proj main | <program> proj | <program> Docs '"
fi
