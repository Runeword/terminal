# shellcheck shell=bash
# A template: Nix fills in each @…@ with a store path, as its
# passthru.tests entry in ../default.nix gives them, before the check runs
# this file.
#
# The glow (tools/status.conf, @glow), on the current window's part of the
# line under the window list: on a switch, lighter ─ between two half-lit
# ones that sweep along it, one way or the other, from its middle out to
# both ends or from both ends in to the middle; then, now and then, light
# that comes out of the part's middle, brighter there than further out, its
# ends going into shadow the while, and fades back as it spreads, a pulse,
# the line still between two.
# tmux-boost plans them (Runeword/tmux-boost's glow.go, whose tests check the
# plans: a kick's sweep at once, its way and speed, the pulses' lengths and
# rests, the plan set again without the sweep), a frame for each 100 ms step
# in each session's @glow_plan, and tmux draws them. First the frames as tmux
# draws them, a session's plan pinned to one frame, as display -p expands the
# line; then the plans tmux-boost writes as a setting changes; then the
# pulses as an attached client draws them, and a switch's sweep. The smoke
# test (../default.nix) checks the glow's colors against @colors, and the
# line's colors and place under the list.

PATH=@tmux@/bin:$PATH

# tools: the PATH with tmux-boost on it, as the wrapper's launcher puts it on
# the server's PATH, for the glow's hooks and its plans. A server started
# without it writes no plan: the frame a test pins stays.
tools=@tmuxBoost@/bin:$PATH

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
# session's muted color, - at its full color, the glow's light in tenths, 1
# to 9, but + for half of it, a sweep's band's edges, and # for all of it,
# its middle, its shadow in tenths of the way to the muted color, A to I, a
# space as is, and ? in any other color. The colors are those tmux gives
# session 1.
cells() {
  awk -v colors="$(tmux display -p -t =1: '#{E:@color_muted} #{E:@color_glow0} #{E:@color_glow1} #{E:@color_glow2} #{E:@color_glow3} #{E:@color_glow4} #{E:@color_glow5} #{E:@color_glow6} #{E:@color_glow7} #{E:@color_glow8} #{E:@color_glow9} #{E:@color_glow10} #{E:@color_dim1} #{E:@color_dim2} #{E:@color_dim3} #{E:@color_dim4} #{E:@color_dim5} #{E:@color_dim6} #{E:@color_dim7} #{E:@color_dim8} #{E:@color_dim9}')" '
    BEGIN {
      split(colors, c, " ")
      for (k = 1; k <= 9; k++) cell[c[k + 12]] = substr("ABCDEFGHI", k, 1)
      cell[c[1]] = "m"
      for (k = 0; k <= 10; k++) cell[c[k + 2]] = k == 0 ? "-" : k == 5 ? "+" : k == 10 ? "#" : k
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

# The frames as tmux draws them under the current window, session 1's plan
# pinned to one frame: "0", the line still, and anything that is no frame
# too; a pulse's light, its halves' cells either side of the middle, lit (h
# to q), at full color (r) or in shadow (H to Q), the rest of the part in
# the shade the frame gives first, at full color or in shadow, a half longer
# than the part's cut to it about the middle, and halves planned for a part
# of odd width drawn the same either side of the middle on an even one, and
# the other way round; then a sweep's way, the cell its front edge is on and
# the light's width. Under window 2, between the other two, its part six
# cells: the band coming in rightwards, crossing, leaving and gone, the light
# two cells wide, one, or two with one cell lit half; leftwards, the line
# mirrored; outwards, from the middle to both ends, and inwards, from both
# ends to the middle. Under window 1, its part four cells after the space the
# line starts with, and window 3, four cells before the space it ends with.
# Under a part of seven cells, whose right half is the longer. And in the
# bar's grey for a session with no color, whose glow is the grey's. Each line
# is the window, the frame, and the cells in brackets. -u: the build has no
# UTF-8 locale, and tmux would print each ─ as _.
drawn=$(
  serve select-window -t =1:2
  draw() {
    tmux set -t =1: @glow_plan "$2" \; select-window -t "=1:$1"
    printf '%s %s [%s]\n' "$1" "$2" "$(tmux -u display -p -t =1: '#{E:status-format[1]}' | cells)"
  }
  for f in 0 - 7 grjlq.qlj grq.q gNq.q gNJjq.qjJ grhijklmnopq.qponmlkjih grjl.qlj gr.h gHrh.hr; do draw 2 "$f"; done
  for f in r0.1 r2.2 r4.2 r6.2 r8.2 r10.2 r1.1 r3.2; do draw 2 "$f"; done
  for f in l0.1 l2.2 l6.2 o0.1 o2.2 o4.2 o6.2 i0.1 i2.2 i4.2 i6.2; do draw 2 "$f"; done
  for f in grpq.qp r0.1 r2.2 l2.2 o2.2 i2.2; do draw 1 "$f"; done
  for f in grpq.qp r2.2 l2.2 o4.2 i4.2; do draw 3 "$f"; done
  tmux rename-window -t =1:2 bbb
  for f in grnp.qpn grjlq.qlj gNjq.qj r6.2 r8.2 l8.2 o2.2 o4.2 o6.2 i2.2 i4.2 i6.2; do draw 2 "$f"; done
  tmux rename-window -t =1:2 bb \; set -u -t =1: @color
  draw 2 grjlq.qlj
  draw 2 r2.2
  tmux kill-server
) || true
expected=$(
  cat <<'EOF'
2 0 [ mmmm------mmmm ]
2 - [ mmmm------mmmm ]
2 7 [ mmmm------mmmm ]
2 grjlq.qlj [ mmmm3+##+3mmmm ]
2 grq.q [ mmmm--##--mmmm ]
2 gNq.q [ mmmmGG##GGmmmm ]
2 gNJjq.qjJ [ mmmmC3##3Cmmmm ]
2 grhijklmnopq.qponmlkjih [ mmmm89##98mmmm ]
2 grjl.qlj [ mmmm3+##+3mmmm ]
2 gr.h [ mmmm--11--mmmm ]
2 gHrh.hr [ mmmmA-11-Ammmm ]
2 r0.1 [ mmmm+-----mmmm ]
2 r2.2 [ mmmm##+---mmmm ]
2 r4.2 [ mmmm-+##+-mmmm ]
2 r6.2 [ mmmm---+##mmmm ]
2 r8.2 [ mmmm-----+mmmm ]
2 r10.2 [ mmmm------mmmm ]
2 r1.1 [ mmmm#+----mmmm ]
2 r3.2 [ mmmm+##+--mmmm ]
2 l0.1 [ mmmm-----+mmmm ]
2 l2.2 [ mmmm---+##mmmm ]
2 l6.2 [ mmmm##+---mmmm ]
2 o0.1 [ mmmm--++--mmmm ]
2 o2.2 [ mmmm+####+mmmm ]
2 o4.2 [ mmmm#+--+#mmmm ]
2 o6.2 [ mmmm------mmmm ]
2 i0.1 [ mmmm+----+mmmm ]
2 i2.2 [ mmmm##++##mmmm ]
2 i4.2 [ mmmm-+##+-mmmm ]
2 i6.2 [ mmmm------mmmm ]
1 grpq.qp [ 9##9mmmmmmmmmm ]
1 r0.1 [ +---mmmmmmmmmm ]
1 r2.2 [ ##+-mmmmmmmmmm ]
1 l2.2 [ -+##mmmmmmmmmm ]
1 o2.2 [ ####mmmmmmmmmm ]
1 i2.2 [ ####mmmmmmmmmm ]
3 grpq.qp [ mmmmmmmmmm9##9 ]
3 r2.2 [ mmmmmmmmmm##+- ]
3 l2.2 [ mmmmmmmmmm-+## ]
3 o4.2 [ mmmmmmmmmm+--+ ]
3 i4.2 [ mmmmmmmmmm-++- ]
2 grnp.qpn [ mmmm-79#97-mmmm ]
2 grjlq.qlj [ mmmm-3+#+3-mmmm ]
2 gNjq.qj [ mmmmGG3#3GGmmmm ]
2 r6.2 [ mmmm---+##+mmmm ]
2 r8.2 [ mmmm-----+#mmmm ]
2 l8.2 [ mmmm#+-----mmmm ]
2 o2.2 [ mmmm+####+-mmmm ]
2 o4.2 [ mmmm#+--+##mmmm ]
2 o6.2 [ mmmm------+mmmm ]
2 i2.2 [ mmmm##+-+##mmmm ]
2 i4.2 [ mmmm-+###+-mmmm ]
2 i6.2 [ mmmm---+---mmmm ]
2 grjlq.qlj [ mmmm3+##+3mmmm ]
2 r2.2 [ mmmm##+---mmmm ]
EOF
)
if [ "$drawn" = "$expected" ]; then
  ok "the glow's frames draw under the current window's part of the line: the part still, or lit about its middle, in tenths of the light, its ends in shadow, or lighter ─ between two half-lit ones, rightwards, leftwards, mirrored, outwards, a light from the middle to each end, and inwards, a light from each end to the middle, over the ─ alone, under the first, a middle and the last window and a part of odd width, in the bar's grey for a session with no color"
else
  fail "the line under windows a, bb and c, the current one's number and the frame, then the cells in brackets (m muted, - full color, 1 to 9 the light in tenths, + half of it, # all of it, A to I the shadow in tenths), were
$drawn
expected
$expected"
fi

# The plans tmux-boost writes: a change to a pulse's or a rest's setting
# plans every session but stacks anew (the hook on after-set-option), each a
# frame for each of the clock's 6000 steps, pulses alone, as long as the
# setting says; and a change to the way of a switch's sweep, or to another
# option, leaves the plans as they are. Each line is the setting, then for
# sessions 1, 2 and stacks the frames, the frames of a sweep and the most
# frames lit in a row (a pulse of 4 steps is lit 3, of 8, 7: its first step
# is still), or none.
planned=$(
  PATH=$tools
  serve new-session -d -s 2 'sleep 600' \; new-session -d -s stacks 'sleep 600'
  runs() {
    for s in 1 2 stacks; do
      tmux show -v -t "=$s:" @glow_plan 2>/dev/null | sed 's/^#{A://; s/}$//' | tr ',' '\n' |
        awk -v s="$s" '
          $0 != "" { n++ }
          /^[rloi]/ { swept++ }
          /^g/ { if (++run > top) top = run; next }
          { run = 0 }
          END { printf "%s:%d:%d:%d|", s, n, swept, top }'
    done
    echo
  }
  # until_ WANT NAME: waits up to 5 s for the plans to be WANT.
  until_() {
    for _ in $(seq 50); do
      [ "$(runs)" = "$1" ] && break
      sleep 0.1
    done
    printf '%s %s\n' "$2" "$(runs)"
  }
  tmux set -g @glow_pulse_min 4 \; set -g @glow_pulse_max 4
  until_ "1:6000:0:3|2:6000:0:3|stacks:0:0:0|" 4
  tmux set -g @glow_rest_min 10 \; set -g @glow_rest_max 10 \; set -g @glow_pulse_min 8 \; set -g @glow_pulse_max 8
  until_ "1:6000:0:7|2:6000:0:7|stacks:0:0:0|" 8
  sleep 0.5
  before=$(tmux show -v -t =1: @glow_plan | cksum)
  tmux set -g @glow_way left \; set -g @glow_speed_min 10 \; set -g @wflash 1
  sleep 0.5
  if [ "$(tmux show -v -t =1: @glow_plan | cksum)" = "$before" ]; then
    echo "another: the same"
  else
    echo "another: planned anew"
  fi
  tmux kill-server
) || true
expected='4 1:6000:0:3|2:6000:0:3|stacks:0:0:0|
8 1:6000:0:7|2:6000:0:7|stacks:0:0:0|
another: the same'
if [ "$planned" = "$expected" ]; then
  ok "a change to a pulse's or a rest's setting plans every session but stacks anew, a frame for each step of the clock, pulses alone, as long as the setting says, and a change to the switch's sweep or to another option leaves the plans be"
else
  fail "the plans of sessions 1, 2 and stacks (frames, frames of a sweep, the most lit in a row), as pulses became 4 steps long, then 8, then as the sweep's way and speed and another option changed, were
$planned
expected
$expected"
fi

# The pulses as an attached client draws them: 8 steps each (0.8 s), 6 steps
# still between two, sampled every 50 ms for 4 s from 1 s after the attach,
# which comes to the session as a switch does and so sweeps first (below).
# Window 2's part, six cells, the other parts muted as they are: in each
# sample, the same either side of the middle and no lighter further out;
# each pulse comes up to nine tenths of the light at the middle or more, its
# ends in shadow the while, and goes back to the line still, two of them or
# more. Prints pulses, or the cells of the samples, one change a line.
pulses=$(
  PATH=$tools
  serve select-window -t =1:2 \; set-hook -g client-attached 'wait-for -S attached'
  tmux set -g @glow_speed_min 20 \; set -g @glow_speed_max 20 \; set -g @glow_pulse_min 8 \; \
    set -g @glow_pulse_max 8 \; set -g @glow_rest_min 6 \; set -g @glow_rest_max 6
  sleep 0.5
  @plainTmux@/bin/tmux -L term -f /dev/null new-session -d -x 100 -y 5 'env -u TMUX tmux -u -T RGB attach -t =1'
  timeout 10 tmux wait-for attached
  sleep 1
  for _ in $(seq 80); do
    @plainTmux@/bin/tmux -L term -u capture-pane -e -p -S 1 -E 1 | cells | sed 's/^ *//; s/ *$//'
    sleep 0.05
  done | uniq | awk '
    BEGIN {
      for (k = 1; k <= 9; k++) {
        level[k] = k
        level[substr("ABCDEFGHI", k, 1)] = -k
      }
      level["-"] = 0
      level["+"] = 5
      level["#"] = 10
    }
    {
      seen = seen $0 "\n"
      if ($0 !~ /^mmmm.{6}mmmm$/) { bad = 1; next }
      lit = 0
      for (i = 1; i <= 6; i++) {
        c = substr($0, 4 + i, 1)
        if (!(c in level)) { bad = 1; next }
        v[i] = level[c]
        if (v[i]) lit++
      }
      if (v[1] != v[6] || v[2] != v[5] || v[3] != v[4] || v[1] > v[2] || v[2] > v[3]) bad = 1
      if (!lit) {
        if (top) { if (top >= 9 && shade) pulses++; else bad = 1 }
        top = shade = 0
        still = 1
        next
      }
      if (v[1] < 0) shade = 1
      if (v[3] > top) top = v[3]
    }
    END { if (!bad && still && pulses >= 2) print "pulses"; else printf "%s", seen }'
  @plainTmux@/bin/tmux -L term kill-server
  tmux kill-server
) || true
if [ "$pulses" = "pulses" ]; then
  ok "an attached client draws the glow's pulses, light out of the middle of the current window's part, the same either side and no lighter further out, brightening to all but all of the light, its ends in shadow the while, then gone, the line still between two, the other windows' parts left as they are"
else
  fail "the line under windows a, bb and c, sampled on an attached client for 4 s, one change a line (m muted, - full color, 1 to 9 the light in tenths, + half of it, # all of it, A to I the shadow in tenths), was
$pulses"
fi

# A switch, as a client makes one: the hook stills the session's line, and
# has tmux-boost plan the session anew, a sweep starting at once, and it
# comes under window 2's part with its light on the part from its first
# frame. Rightwards at 20 cells a second, then still for 10 minutes, so that
# no pulse comes in the way; window 1, current before, lit up whole until
# the switch. Sampled every 30 ms from the switch for 1.5 s: the part's
# cells, one change a line, show the line still, then the band within 0.5 s,
# its light on the part (the band's second frame, or its third where
# tmux-boost took a step to write the plan), then go forward to the line
# still. Then the plan has no sweep left: tmux-boost set it again without
# it, so that it doesn't come round. Then a label for another window leaves
# the plan be, and a label for the current window, or a new name, has
# tmux-boost plan it anew (another token), for the width its part has then.
# Prints swept, settled and how each change left the plan, or what was seen.
switched=$(
  PATH=$tools
  serve set-hook -g client-attached 'wait-for -S attached'
  tmux set -g @glow_way right \; set -g @glow_speed_min 20 \; set -g @glow_speed_max 20 \; \
    set -g @glow_rest_min 6000 \; set -g @glow_rest_max 6000
  sleep 0.5
  @plainTmux@/bin/tmux -L term -f /dev/null new-session -d -x 100 -y 5 'env -u TMUX tmux -u -T RGB attach -t =1'
  timeout 10 tmux wait-for attached
  sleep 1
  tmux set -t =1: @glow_plan 10
  sleep 0.2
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
      } else if ($2 != "mmmm------mmmm") bad = 1
    }
    END { if (first >= 2 && first <= 3 && at <= 17 && !bad) print "swept"; else printf "%s", seen }'
  left=$(tmux show -v -t =1: @glow_plan | sed 's/^#{A://; s/}$//' | tr ',' '\n' | grep -c '^[rloi]')
  [ "$left" = 0 ] && echo settled || echo "a sweep of $left frames left in the plan"
  # anew WHAT COMMAND…: runs the tmux command, then waits up to 2 s for
  # another token, and says whether one came.
  anew() {
    what=$1
    shift
    token=$(tmux show -v -t =1: @glow_token)
    tmux "$@"
    for _ in $(seq 20); do
      [ "$(tmux show -v -t =1: @glow_token)" != "$token" ] && break
      sleep 0.1
    done
    if [ "$(tmux show -v -t =1: @glow_token)" != "$token" ]; then echo "$what: planned anew"; else echo "$what: the same"; fi
  }
  anew "another window's label" set -w -t =1:1 @wlabel other
  anew "its label" set -w -t =1:2 @wlabel label
  anew "its name" rename-window -t =1:2 renamed
  @plainTmux@/bin/tmux -L term kill-server
  tmux kill-server
) || true
if [ "$switched" = "swept
settled
another window's label: the same
its label: planned anew
its name: planned anew" ]; then
  ok "a switch to a window stills the line and sweeps under the window at once, its light on the part from the first frame, and the plan keeps no sweep once it is over; the current window's new label or name plans the glow anew, another window's does not"
else
  fail "window 2's part, sampled every 30 ms from a switch to it (the sample, then m muted, - full color, + edge, # middle), then the plan, was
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

# And the glow, drawn every 100 ms, reads its frame once a frame (@glow),
# and the part's width, the dear one, for a sweep's or a pulse's frame
# alone, once (@glow_pick, once in each of the two branches that hand them
# on), and the templates the numbers go on to neither: @glow names
# @glow_plan once and @glow_width not, @glow_pick @glow_width twice and
# @glow_plan not, and @glow_s, @glow_mid and @glow_g neither.
read=$(
  fresh
  tmux start-server \; show -gv @glow \; show -gv @glow_pick \; show -gv @glow_s \; show -gv @glow_mid \; show -gv @glow_g \; kill-server 2>/dev/null
) || true
read=$(printf '%s\n' "$read" | awk '{ print gsub(/@glow_width/, "&") gsub(/@glow_plan/, "&") }' | paste -sd' ' -)
if [ "$read" = "01 20 00 00 00" ]; then
  ok "the glow, drawn every 100 ms, reads its frame once a frame, and the part's width once for a sweep's or a pulse's frame alone"
else
  fail "how often @glow, then @glow_pick, @glow_s, @glow_mid and @glow_g name @glow_width and @glow_plan are '$read', expected '01 20 00 00 00'"
fi
