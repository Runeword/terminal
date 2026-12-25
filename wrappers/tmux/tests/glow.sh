# shellcheck shell=bash
# A template: Nix fills in each @…@ with a store path, as its
# passthru.tests entry in ../default.nix gives them, before the check runs
# this file.
#
# The glow (tools/status.conf, @glow): lighter ─ between two half-lit ones
# that run along the current window's part of the line under the window
# list, one way or the other, from its middle out to both ends or from both
# ends in to the middle, a few cells a step of 100 ms, the light as many
# cells wide, from where its first edge comes onto the part to where its last
# one leaves it, then the line still a while; each sweep its own way, at a
# speed of its own and some steps after the one before it, each in a range.
# First each step, the clock pinned (@glow_clock), the way and each range one
# value, as display -p expands the line; then each sweep of the clock's 10
# minutes, the ways and the ranges as they come; then the clock running, as
# an attached client draws it. The smoke test (../default.nix) checks the
# glow's colors against @colors, and the line's colors and place under the
# list.

# tmux-tools, which the hooks on a switch run, on the PATH of every server the
# test starts, as the wrapper's launcher puts it there.
PATH=@tmux@/bin:@tmuxTools@/bin:$PATH

# Each test's tmux runs on a socket directory of its own: kill-server returns
# before the server has exited.
fresh() { TMUX_TMPDIR=$(mktemp -d) && export TMUX_TMPDIR; }

# serve ARGS…: the tmux under test with session 1 of windows a, bb and c, each
# running sleep (a shell would only slow the test down), then ARGS, tmux
# commands with \; between them.
serve() {
  fresh
  tmux start-server \; set -g default-shell "$(command -v sh)" \; \
    new-session -d -s 1 -n a 'sleep 600' \; new-window -d -t =1: -n bb 'sleep 600' \; \
    new-window -d -t =1: -n c 'sleep 600' \; "$@"
}

# cells: the line under the window list on stdin, as tmux expands it (#[…]
# styles) or as a client draws it (SGR), each cell as a character: m in the
# session's muted color, - at its full color, + and # in the glow's edge and
# middle colors, a space as is, and ? in any other color. The colors are
# those tmux gives session 1.
cells() {
  awk -v colors="$(tmux display -p -t =1: '#{E:@color_muted} #{?@color,#{@color},#7a7c9e} #{E:@color_glow_edge} #{E:@color_glow}')" '
    BEGIN {
      split(colors, c, " ")
      cell[c[1]] = "m"
      cell[c[2]] = "-"
      cell[c[3]] = "+"
      cell[c[4]] = "#"
    }
    {
      s = $0
      fg = ""
      out = ""
      gsub(/─/, "~", s)
      while (s != "") {
        if (match(s, /^#\[[^]]*\]/)) {
          st = substr(s, 3, RLENGTH - 3)
          if (match(st, /fg=#[0-9a-f]+/)) fg = substr(st, RSTART + 3, RLENGTH - 3)
          s = substr(s, length(st) + 4)
          continue
        }
        if (match(s, /^\033\[[0-9;:]*m/)) {
          q = substr(s, 3, RLENGTH - 3)
          if (match(q, /38;2;[0-9]+;[0-9]+;[0-9]+/)) {
            split(substr(q, RSTART + 5, RLENGTH - 5), v, ";")
            fg = sprintf("#%02x%02x%02x", v[1], v[2], v[3])
          }
          s = substr(s, length(q) + 4)
          continue
        }
        ch = substr(s, 1, 1)
        out = out (ch == " " ? " " : ch != "~" ? "!" : (fg in cell) ? cell[fg] : "?")
        s = substr(s, 2)
      }
      print out
    }'
}

# way W: the sweeps go W, right, left, out, in or any (each its own of those).
# speeds A B, gaps C D: the sweeps' speeds from A to B cells a second, and
# the steps from one sweep's start to the next's from C to D.
way() { tmux set -g @glow_way "$1"; }
speeds() { tmux set -g @glow_speed_min "$1" \; set -g @glow_speed_max "$2"; }
gaps() { tmux set -g @glow_gap_min "$1" \; set -g @glow_gap_max "$2"; }

# Each step of the sweep, under the current window, as tmux expands the line
# with the clock pinned, each range one value: 20 cells a second, two a
# step, a sweep every 35 steps, from the slot's first step, the light two
# cells wide. Window 2
# between the other two, its part six cells, the band on it for 6 / 2 + 2
# steps; window 1, its part four cells after the space the line starts with;
# window 3, four cells before the space it ends with; and window 2 again with
# no session color, in the bar's grey, whose glow is the grey's. Then the
# light one cell wide and a cell a step, 10 a second, a sweep every 26 steps;
# at 5, the light on each cell two steps; at 15, a cell a step and two in
# turn, the light as wide as the cells it passed. Then a part
# of seven cells, whose light leaves it one cell wide. Then all of it again
# leftwards, the line mirrored, and outwards, the part's left half leftwards
# and its right half rightwards, each light coming in at the middle, the
# right half the longer when the part is odd, and inwards, the left half
# rightwards and the right half leftwards, the lights meeting at the middle.
# Each line is the way, the
# current window's
# number, the step and the cells in brackets. -u: the build has no UTF-8
# locale, and tmux would print each ─ as _.
steps=$(
  serve select-window -t =1:2
  step() {
    tmux set -g @glow_clock "$2" \; select-window -t "=1:$1"
    printf '%s %s %s [%s]\n' "$(tmux show -gv @glow_way)" "$1" "$2" "$(tmux -u display -p -t =1: '#{E:status-format[1]}' | cells)"
  }
  way right
  speeds 20 20
  gaps 35 35
  for q in 0 1 2 3 4 5 34 35; do step 2 "$q"; done
  for q in 0 1 2 3 4 34 35; do step 1 "$q"; done
  for q in 1 2 3; do step 3 "$q"; done
  tmux set -u -t =1: @color
  step 2 2
  tmux set -t =1: @color '#90b7ff'
  speeds 10 10
  gaps 26 26
  for q in 0 1 2 3 4 5 6 7 8 25 26; do step 2 "$q"; done
  speeds 5 5
  for q in 0 1 2 3 4 5 14 15 16; do step 2 "$q"; done
  speeds 15 15
  for q in 1 2 3 4 5 6; do step 2 "$q"; done
  speeds 20 20
  gaps 35 35
  tmux rename-window -t =1:2 bbb
  for q in 3 4 5 34 35; do step 2 "$q"; done
  tmux rename-window -t =1:2 bb
  way left
  for q in 0 1 2 3 4 5 35; do step 2 "$q"; done
  for q in 0 1 2 3 4; do step 1 "$q"; done
  for q in 1 2 3; do step 3 "$q"; done
  speeds 10 10
  gaps 26 26
  for q in 1 2 3 7 8; do step 2 "$q"; done
  speeds 20 20
  gaps 35 35
  tmux rename-window -t =1:2 bbb
  for q in 0 3 4 5; do step 2 "$q"; done
  tmux rename-window -t =1:2 bb
  way out
  for q in 0 1 2 3 35; do step 2 "$q"; done
  for q in 0 1 2 3; do step 1 "$q"; done
  for q in 0 1 2 3; do step 3 "$q"; done
  tmux rename-window -t =1:2 bbb
  for q in 0 1 2 3 4; do step 2 "$q"; done
  tmux rename-window -t =1:2 bb
  way in
  for q in 0 1 2 3 35; do step 2 "$q"; done
  for q in 0 1 2 3; do step 1 "$q"; done
  for q in 0 1 2 3; do step 3 "$q"; done
  tmux rename-window -t =1:2 bbb
  for q in 0 1 2 3 4; do step 2 "$q"; done
  tmux kill-server
) || true
expected=$(
  cat <<'EOF'
right 2 0 [ mmmm+-----mmmm ]
right 2 1 [ mmmm##+---mmmm ]
right 2 2 [ mmmm-+##+-mmmm ]
right 2 3 [ mmmm---+##mmmm ]
right 2 4 [ mmmm-----+mmmm ]
right 2 5 [ mmmm------mmmm ]
right 2 34 [ mmmm------mmmm ]
right 2 35 [ mmmm+-----mmmm ]
right 1 0 [ +---mmmmmmmmmm ]
right 1 1 [ ##+-mmmmmmmmmm ]
right 1 2 [ -+##mmmmmmmmmm ]
right 1 3 [ ---+mmmmmmmmmm ]
right 1 4 [ ----mmmmmmmmmm ]
right 1 34 [ ----mmmmmmmmmm ]
right 1 35 [ +---mmmmmmmmmm ]
right 3 1 [ mmmmmmmmmm##+- ]
right 3 2 [ mmmmmmmmmm-+## ]
right 3 3 [ mmmmmmmmmm---+ ]
right 2 2 [ mmmm-+##+-mmmm ]
right 2 0 [ mmmm+-----mmmm ]
right 2 1 [ mmmm#+----mmmm ]
right 2 2 [ mmmm+#+---mmmm ]
right 2 3 [ mmmm-+#+--mmmm ]
right 2 4 [ mmmm--+#+-mmmm ]
right 2 5 [ mmmm---+#+mmmm ]
right 2 6 [ mmmm----+#mmmm ]
right 2 7 [ mmmm-----+mmmm ]
right 2 8 [ mmmm------mmmm ]
right 2 25 [ mmmm------mmmm ]
right 2 26 [ mmmm+-----mmmm ]
right 2 0 [ mmmm+-----mmmm ]
right 2 1 [ mmmm+-----mmmm ]
right 2 2 [ mmmm#+----mmmm ]
right 2 3 [ mmmm#+----mmmm ]
right 2 4 [ mmmm+#+---mmmm ]
right 2 5 [ mmmm+#+---mmmm ]
right 2 14 [ mmmm-----+mmmm ]
right 2 15 [ mmmm-----+mmmm ]
right 2 16 [ mmmm------mmmm ]
right 2 1 [ mmmm#+----mmmm ]
right 2 2 [ mmmm+##+--mmmm ]
right 2 3 [ mmmm--+#+-mmmm ]
right 2 4 [ mmmm---+##mmmm ]
right 2 5 [ mmmm-----+mmmm ]
right 2 6 [ mmmm------mmmm ]
right 2 3 [ mmmm---+##+mmmm ]
right 2 4 [ mmmm-----+#mmmm ]
right 2 5 [ mmmm-------mmmm ]
right 2 34 [ mmmm-------mmmm ]
right 2 35 [ mmmm+------mmmm ]
left 2 0 [ mmmm-----+mmmm ]
left 2 1 [ mmmm---+##mmmm ]
left 2 2 [ mmmm-+##+-mmmm ]
left 2 3 [ mmmm##+---mmmm ]
left 2 4 [ mmmm+-----mmmm ]
left 2 5 [ mmmm------mmmm ]
left 2 35 [ mmmm-----+mmmm ]
left 1 0 [ ---+mmmmmmmmmm ]
left 1 1 [ -+##mmmmmmmmmm ]
left 1 2 [ ##+-mmmmmmmmmm ]
left 1 3 [ +---mmmmmmmmmm ]
left 1 4 [ ----mmmmmmmmmm ]
left 3 1 [ mmmmmmmmmm-+## ]
left 3 2 [ mmmmmmmmmm##+- ]
left 3 3 [ mmmmmmmmmm+--- ]
left 2 1 [ mmmm----+#mmmm ]
left 2 2 [ mmmm---+#+mmmm ]
left 2 3 [ mmmm--+#+-mmmm ]
left 2 7 [ mmmm+-----mmmm ]
left 2 8 [ mmmm------mmmm ]
left 2 0 [ mmmm------+mmmm ]
left 2 3 [ mmmm+##+---mmmm ]
left 2 4 [ mmmm#+-----mmmm ]
left 2 5 [ mmmm-------mmmm ]
out 2 0 [ mmmm--++--mmmm ]
out 2 1 [ mmmm+####+mmmm ]
out 2 2 [ mmmm#+--+#mmmm ]
out 2 3 [ mmmm------mmmm ]
out 2 35 [ mmmm--++--mmmm ]
out 1 0 [ -++-mmmmmmmmmm ]
out 1 1 [ ####mmmmmmmmmm ]
out 1 2 [ +--+mmmmmmmmmm ]
out 1 3 [ ----mmmmmmmmmm ]
out 3 0 [ mmmmmmmmmm-++- ]
out 3 1 [ mmmmmmmmmm#### ]
out 3 2 [ mmmmmmmmmm+--+ ]
out 3 3 [ mmmmmmmmmm---- ]
out 2 0 [ mmmm--++---mmmm ]
out 2 1 [ mmmm+####+-mmmm ]
out 2 2 [ mmmm#+--+##mmmm ]
out 2 3 [ mmmm------+mmmm ]
out 2 4 [ mmmm-------mmmm ]
in 2 0 [ mmmm+----+mmmm ]
in 2 1 [ mmmm##++##mmmm ]
in 2 2 [ mmmm-+##+-mmmm ]
in 2 3 [ mmmm------mmmm ]
in 2 35 [ mmmm+----+mmmm ]
in 1 0 [ +--+mmmmmmmmmm ]
in 1 1 [ ####mmmmmmmmmm ]
in 1 2 [ -++-mmmmmmmmmm ]
in 1 3 [ ----mmmmmmmmmm ]
in 3 0 [ mmmmmmmmmm+--+ ]
in 3 1 [ mmmmmmmmmm#### ]
in 3 2 [ mmmmmmmmmm-++- ]
in 3 3 [ mmmmmmmmmm---- ]
in 2 0 [ mmmm+-----+mmmm ]
in 2 1 [ mmmm##+-+##mmmm ]
in 2 2 [ mmmm-+###+-mmmm ]
in 2 3 [ mmmm---+---mmmm ]
in 2 4 [ mmmm-------mmmm ]
EOF
)
if [ "$steps" = "$expected" ]; then
  ok "the glow runs along the current window's part of the line, rightwards, leftwards, mirrored, outwards, a light from the middle to each end, and inwards, a light from each end to the middle, lighter ─ between two half-lit ones, at 5 to 20 cells a second, the light as wide as the cells it passed in a step, one at least, from where its first edge comes on to where its last leaves, then rests until the next sweep, over the ─ alone, under the first, a middle and the last window and a part of odd width, in the bar's grey for a session with no color"
else
  fail "the line under windows a, bb and c, the way, the current one's number and the step, then the cells in brackets (m muted, - full color, + edge, # middle), were
$steps
expected
$expected"
fi

# A kick (@glow_kick, which a switch sets, below) at step 1000 under window
# 2, the clock pinned, rightwards at 20 cells a second, a sweep every 35
# steps: the sweep scheduled at 980 plays, the kick's from 1000 at once, its
# light on the part from its first frame, the one scheduled at 1015, a slot
# from the kick, stays out, and the one at 1050 plays. A kick at 5990 sweeps
# on round the clock, and keeps out the sweep scheduled at its 0. And with a
# sweep every 25 to 55 steps, a kick's sweep starts at once all the same, not
# some steps into the slot as a scheduled one does. Each line is the step and
# window 2's part.
kicked=$(
  serve select-window -t =1:2
  way right
  speeds 20 20
  gaps 35 35
  at() {
    tmux set -g @glow_clock "$1"
    printf '%s %s\n' "$1" "$(tmux -u display -p -t =1: '#{E:status-format[1]}' | cells | cut -c6-11)"
  }
  tmux set -w -t =1:2 @glow_kick 1000
  for c in 980 999 1000 1001 1004 1005 1015 1050; do at "$c"; done
  tmux set -w -t =1:2 @glow_kick 5990
  for c in 5990 5991 5995 0 3; do at "$c"; done
  gaps 25 55
  for k in 2345 4100; do
    tmux set -w -t =1:2 @glow_kick "$k"
    for c in "$k" $((k + 1)); do at "$c"; done
  done
  tmux kill-server
) || true
expected=$(
  cat <<'EOF'
980 +-----
999 ------
1000 ##+---
1001 -+##+-
1004 ------
1005 ------
1015 ------
1050 +-----
5990 ##+---
5991 -+##+-
5995 ------
0 ------
3 ------
2345 ##+---
2346 -+##+-
4100 ##+---
4101 -+##+-
EOF
)
if [ "$kicked" = "$expected" ]; then
  ok "a kick sweeps at once from its step, its light on the part from the first frame, whatever the gaps, round the clock too, and keeps out a scheduled sweep that would start within a slot of it"
else
  fail "window 2's part at each step, with kicks at 1000 and 5990 (m muted, - full color, + edge, # middle), was
$kicked
expected
$expected"
fi

# Each sweep of the clock's 10 minutes, the ranges as tmux.conf sets them,
# under window 2's part of six cells, each step as tmux expands the line: a
# sweep in each slot of 40 steps, 150; each going right, left, out or in,
# coming in at the left end, the right one, the middle or both ends, each
# way 20 times or more; each at 5 to 40 cells a second, on the part 3 to 16
# steps (2 to 10 outwards and inwards, their lights a half each), some sweeps
# slow, 10 steps or more, some fast, 4 or fewer, five lengths or more; each
# starting 25 to 55 steps after the one before it, the last's next being the
# first's, the clock come round; and the gaps varying, ten or more seen. The
# other windows' parts stay as they are. Prints random, or what was seen. The
# steps are a file of commands that tmux runs in one call (source-file): a
# call's command line can be only so long.
scan=$(
  serve select-window -t =1:2
  for c in $(seq 0 5999); do
    printf "set -g @glow_clock %s ; display -p -t =1: '#{E:status-format[1]}'\n" "$c"
  done >"$HOME/steps.conf"
  tmux -u source-file "$HOME/steps.conf" | cells | awk '
    { z = substr($0, 6, 6) }
    substr($0, 1, 5) substr($0, 12) != " mmmmmmmm " { bad = bad " muted" }
    {
      rest = z == "------"
      if (!rest && (NR == 1 || was)) {
        start[++n] = NR - 1
        if (z == "+-----") way[n] = "right"
        else if (z == "-----+") way[n] = "left"
        else if (z == "--++--") way[n] = "out"
        else if (z == "+----+") way[n] = "in"
        else bad = bad " start" n
        ways[way[n]]++
      }
      if (!rest) {
        steps[n]++
      }
      was = rest
    }
    END {
      for (i = 1; i <= n; i++) {
        if (way[i] == "out" || way[i] == "in") {
          if (steps[i] < 2 || steps[i] > 10) bad = bad " sweep" i
        } else {
          if (steps[i] < 3 || steps[i] > 16) bad = bad " sweep" i
          if (steps[i] >= 10) slow++
          if (steps[i] <= 4) fast++
          if (!(steps[i] in lengths)) lengths[steps[i]] = ++long
        }
        gap = (i < n ? start[i + 1] : start[1] + 6000) - start[i]
        if (gap < 25 || gap > 55) bad = bad " gap" gap
        if (!(gap in gaps)) distinct++
        gaps[gap] = 1
      }
      if (n == 150 && !bad && ways["right"] >= 20 && ways["left"] >= 20 && ways["out"] >= 20 && ways["in"] >= 20 && slow && fast && long >= 5 && distinct >= 10) print "random"
      else printf "%d sweeps, %d right %d left %d out %d in, %d slow %d fast %d lengths, %d gaps,%s\n", n, ways["right"], ways["left"], ways["out"], ways["in"], slow, fast, long, distinct, bad
    }'
  tmux kill-server
) || true
if [ "$scan" = "random" ]; then
  ok "each sweep goes its own way, right, left, out from the middle or in from both ends, at a speed of its own, 5 to 40 cells a second, some slow and some fast, and 2.5 to 5.5 s after the one before it, all three varying from one sweep to the next, one sweep a slot of 4 s all through the clock's 10 minutes"
else
  fail "the sweeps of the clock's 10 minutes under a part of six cells were: $scan"
fi

# The clock running, as an attached client draws the line, sampled every
# 50 ms for 4 s, longer than two cycles: rightwards, two cells a step and a
# sweep every 14 steps (1.4 s). The cells of each sample are those of a step
# (above), the muted parts as they are; the steps of the band go forward, a
# sweep at a time, the rest between two; and the samples catch the band at
# three of its five steps or more, and the rest. The samples start 0.3 s on
# from the attach, which comes to the session as a switch does and so kicks
# a sweep (below), that cuts the one it finds. Prints sweeps, or the cells of
# the samples, one change a line.
sweeps=$(
  serve select-window -t =1:2 \; set-hook -g client-attached 'wait-for -S attached'
  way right
  speeds 20 20
  gaps 14 14
  @plainTmux@/bin/tmux -L term -f /dev/null new-session -d -x 100 -y 5 'env -u TMUX tmux -u -T RGB attach -t =1'
  timeout 10 tmux wait-for attached
  sleep 0.3
  for _ in $(seq 80); do
    @plainTmux@/bin/tmux -L term -u capture-pane -e -p -S 1 -E 1 | cells | sed 's/^ *//; s/ *$//'
    sleep 0.05
  done | uniq | awk -v band='+-----,##+---,-+##+-,---+##,-----+' '
    BEGIN { n = split(band, b, ","); for (i = 1; i <= n; i++) step["mmmm" b[i] "mmmm"] = i }
    {
      seen = seen $0 "\n"
      if ($0 == "mmmm------mmmm") {
        rest = 1
        last = 0
      } else if (!($0 in step)) {
        bad = 1
      } else {
        if (step[$0] <= last) bad = 1
        last = step[$0]
        if (!(last in at)) {
          at[last] = 1
          steps++
        }
      }
    }
    END { if (!bad && rest && steps >= 3) print "sweeps"; else printf "%s", seen }'
  @plainTmux@/bin/tmux -L term kill-server
  tmux kill-server
) || true
if [ "$sweeps" = "sweeps" ]; then
  ok "an attached client draws the glow running on its own, a step at a time and a sweep at a time with rests between, the other windows' parts left as they are"
else
  fail "the line under windows a, bb and c, sampled on an attached client for 4 s, one change a line (m muted, - full color, + edge, # middle), was
$sweeps"
fi

# A switch, as a client makes one: the hook has tmux-tools set the window's
# kick, and its sweep comes under window 2's part at once, from its first
# steps. Rightwards at 20 cells a second, a slot of 10 minutes, so that no
# scheduled sweep comes in the way. Sampled every 30 ms from the switch for
# 1.5 s: the part's cells, one change a line, show the band within 0.5 s,
# its light on the part from its first frame (the band's second step, or its
# third where a sample falls between), then go forward to the rest. Prints
# swept, or what was seen.
switched=$(
  serve set-hook -g client-attached 'wait-for -S attached'
  way right
  speeds 20 20
  gaps 6000 6000
  @plainTmux@/bin/tmux -L term -f /dev/null new-session -d -x 100 -y 5 'env -u TMUX tmux -u -T RGB attach -t =1'
  timeout 10 tmux wait-for attached
  tmux select-window -t =1:2
  for i in $(seq 50); do
    printf '%s ' "$i"
    @plainTmux@/bin/tmux -L term -u capture-pane -e -p -S 1 -E 1 | cells | sed 's/^ *//; s/ *$//'
    sleep 0.03
  done | awk '$2 != last { print; last = $2 }' | awk -v band='+-----,##+---,-+##+-,---+##,-----+' '
    BEGIN { n = split(band, b, ","); for (i = 1; i <= n; i++) step["mmmm" b[i] "mmmm"] = i }
    {
      seen = seen $0 "\n"
      if ($2 in step) {
        if (!first) { first = step[$2]; at = $1 }
        if (step[$2] <= last) bad = 1
        last = step[$2]
      } else if (first && $2 != "mmmm------mmmm") bad = 1
    }
    END { if (first >= 2 && first <= 3 && at <= 17 && !bad) print "swept"; else printf "%s", seen }'
  @plainTmux@/bin/tmux -L term kill-server
  tmux kill-server
) || true
if [ "$switched" = "swept" ]; then
  ok "a switch to a window sweeps under it at once, from the sweep's first steps"
else
  fail "window 2's part, sampled every 30 ms from a switch to it (the sample, then m muted, - full color, + edge, # middle), was
$switched"
fi

# The glow redraws the bar every 100 ms, as long as tmux runs, so the widths
# the session's label and the pad are laid out from, each a loop over
# windows, are measured once a place they are drawn at, and put into the
# templates as numbers: status-left's label, the pad after the last window and
# the line under the list each measure the session numbers and the free room
# once, and the templates they fill in measure neither.
measured=$(
  fresh
  tmux start-server \; show -gv @wsession \; show -gv @wpad \; show -gv 'status-format[1]' \; \
    show -gv @wsession_t \; show -gv @wsession_l \; show -gv @wsizes \; show -gv @wpad_l \; show -gv @wline_l \; \
    kill-server 2>/dev/null
) || true
measured=$(printf '%s\n' "$measured" | awk '{ print gsub(/@snumbers_width/, "&") gsub(/@wfree/, "&") gsub(/@wlist_width/, "&") }' | paste -sd' ' -)
if [ "$measured" = "110 110 110 000 000 000 000 000" ]; then
  ok "the bar, drawn every 100 ms, measures the widths its label and pad are laid out from once a place it draws them"
else
  fail "how often @wsession, @wpad, status-format[1], then the templates @wsession_t, @wsession_l, @wsizes, @wpad_l and @wline_l name @snumbers_width, @wfree and @wlist_width are '$measured', expected '110 110 110 000 000 000 000 000'"
fi

# And the glow, worked out every 100 ms, reads the clock and the part's
# width, the dear ones, once a frame (@glow), and the templates the numbers go
# on to read neither: @glow names @glow_clock and @glow_width once each, and
# @glow_when, @glow_pick, @glow_rate, @glow_start and @glow_s neither.
read=$(
  fresh
  tmux start-server \; show -gv @glow \; show -gv @glow_when \; show -gv @glow_pick \; \
    show -gv @glow_rate \; show -gv @glow_start \; show -gv @glow_s \; kill-server 2>/dev/null
) || true
read=$(printf '%s\n' "$read" | awk '{ print gsub(/@glow_clock/, "&") gsub(/@glow_width/, "&") }' | paste -sd' ' -)
if [ "$read" = "11 00 00 00 00 00" ]; then
  ok "the glow, worked out every 100 ms, reads the clock and the part's width once a frame"
else
  fail "how often @glow, then @glow_when, @glow_pick, @glow_rate, @glow_start and @glow_s name @glow_clock and @glow_width are '$read', expected '11 00 00 00 00 00'"
fi
