# shellcheck shell=bash
# A template: Nix fills in each @…@ with a store path, as its
# passthru.tests entry in ../default.nix gives them, before the check runs
# this file.
#
# The glow (tools/status.conf, @glow): lighter ─ between two half-lit ones
# that run along the current window's part of the line under the window
# list, one way or the other, from its middle out to both ends or from both
# ends in to the middle, then the line still a while. tmux-tools plans the
# sweeps (packages/tmux-tools/glow.go, whose tests check the plans: the
# gaps, the ways and speeds, a kick's sweep at once), a frame for each 100 ms
# step in each session's @glow_plan, and tmux draws them. First the frames as
# tmux draws them, a session's plan pinned to one frame, as display -p
# expands the line; then the plans tmux-tools writes as a setting changes;
# then the sweeps as an attached client draws them, on their own and on a
# switch. The smoke test (../default.nix) checks the glow's colors against
# @colors, and the line's colors and place under the list.

PATH=@tmux@/bin:$PATH

# tools: the PATH with tmux-tools on it, as the wrapper's launcher puts it on
# the server's PATH, for the glow's hooks and its plans. A server started
# without it writes no plan: the frame a test pins stays.
tools=@tmuxTools@/bin:$PATH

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

# The frames as tmux draws them under the current window, session 1's plan
# pinned to one frame: "-", the line still; then a sweep's way, the cell its
# front edge is on and the light's width. Rightwards under window 2, between
# the other two, its part six cells: the band coming in, crossing, leaving
# and gone, the light two cells wide, one, or two with one cell lit half;
# leftwards, the line mirrored; outwards, from the middle to both ends, and
# inwards, from both ends to the middle. Under window 1, its part four cells
# after the space the line starts with, and window 3, four cells before the
# space it ends with. Under a part of seven cells, whose right half is the
# longer. And in the bar's grey for a session with no color, whose glow is
# the grey's. Each line is the window, the frame, and the cells in brackets.
# -u: the build has no UTF-8 locale, and tmux would print each ─ as _.
drawn=$(
  serve select-window -t =1:2
  draw() {
    tmux set -t =1: @glow_plan "$2" \; select-window -t "=1:$1"
    printf '%s %s [%s]\n' "$1" "$2" "$(tmux -u display -p -t =1: '#{E:status-format[1]}' | cells)"
  }
  for f in - r0.1 r2.2 r4.2 r6.2 r8.2 r10.2 r1.1 r3.2; do draw 2 "$f"; done
  for f in l0.1 l2.2 l6.2 o0.1 o2.2 o4.2 o6.2 i0.1 i2.2 i4.2 i6.2; do draw 2 "$f"; done
  for f in r0.1 r2.2 l2.2 o2.2 i2.2; do draw 1 "$f"; done
  for f in r2.2 l2.2 o4.2 i4.2; do draw 3 "$f"; done
  tmux rename-window -t =1:2 bbb
  for f in r6.2 r8.2 l8.2 o2.2 o4.2 o6.2 i2.2 i4.2 i6.2; do draw 2 "$f"; done
  tmux rename-window -t =1:2 bb \; set -u -t =1: @color
  draw 2 r2.2
  tmux kill-server
) || true
expected=$(
  cat <<'EOF'
2 - [ mmmm------mmmm ]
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
1 r0.1 [ +---mmmmmmmmmm ]
1 r2.2 [ ##+-mmmmmmmmmm ]
1 l2.2 [ -+##mmmmmmmmmm ]
1 o2.2 [ ####mmmmmmmmmm ]
1 i2.2 [ ####mmmmmmmmmm ]
3 r2.2 [ mmmmmmmmmm##+- ]
3 l2.2 [ mmmmmmmmmm-+## ]
3 o4.2 [ mmmmmmmmmm+--+ ]
3 i4.2 [ mmmmmmmmmm-++- ]
2 r6.2 [ mmmm---+##+mmmm ]
2 r8.2 [ mmmm-----+#mmmm ]
2 l8.2 [ mmmm#+-----mmmm ]
2 o2.2 [ mmmm+####+-mmmm ]
2 o4.2 [ mmmm#+--+##mmmm ]
2 o6.2 [ mmmm------+mmmm ]
2 i2.2 [ mmmm##+-+##mmmm ]
2 i4.2 [ mmmm-+###+-mmmm ]
2 i6.2 [ mmmm---+---mmmm ]
2 r2.2 [ mmmm##+---mmmm ]
EOF
)
if [ "$drawn" = "$expected" ]; then
  ok "the glow's frames draw under the current window's part of the line, lighter ─ between two half-lit ones, rightwards, leftwards, mirrored, outwards, a light from the middle to each end, and inwards, a light from each end to the middle, over the ─ alone, under the first, a middle and the last window and a part of odd width, in the bar's grey for a session with no color"
else
  fail "the line under windows a, bb and c, the current one's number and the frame, then the cells in brackets (m muted, - full color, + edge, # middle), were
$drawn
expected
$expected"
fi

# The plans tmux-tools writes: a change to a setting of the glow plans every
# session but stacks anew (the hook on after-set-option), each a frame for
# each of the clock's 6000 steps, its sweeps the setting's way; and a change
# to another option leaves the plans as they are. Each line is the setting,
# then for sessions 1, 2 and stacks the frames and the ways of their sweeps
# (the still frames before the first left out), or none.
planned=$(
  PATH=$tools
  serve new-session -d -s 2 'sleep 600' \; new-session -d -s stacks 'sleep 600'
  ways() {
    for s in 1 2 stacks; do
      tmux show -v -t "=$s:" @glow_plan 2>/dev/null | sed 's/^#{A://; s/}$//' | tr ',' '\n' |
        awk -v s="$s" '$0 != "" { n++; w[substr($0, 1, 1)] = 1 } END { printf "%s:%d:", s, n; for (i = 1; i <= 4; i++) if (substr("rloi", i, 1) in w) printf "%s", substr("rloi", i, 1); printf "|" }'
    done
    echo
  }
  # until_ WANT NAME: waits up to 5 s for the plans to be WANT.
  until_() {
    for _ in $(seq 50); do
      [ "$(ways)" = "$1" ] && break
      sleep 0.1
    done
    printf '%s %s\n' "$2" "$(ways)"
  }
  tmux set -g @glow_way out
  until_ "1:6000:o|2:6000:o|stacks:0:|" out
  tmux set -g @glow_way in
  until_ "1:6000:i|2:6000:i|stacks:0:|" in
  sleep 0.5
  before=$(tmux show -v -t =1: @glow_plan | cksum)
  tmux set -g @wflash 1
  sleep 0.5
  if [ "$(tmux show -v -t =1: @glow_plan | cksum)" = "$before" ]; then
    echo "another: the same"
  else
    echo "another: planned anew"
  fi
  tmux kill-server
) || true
expected='out 1:6000:o|2:6000:o|stacks:0:|
in 1:6000:i|2:6000:i|stacks:0:|
another: the same'
if [ "$planned" = "$expected" ]; then
  ok "a change to a setting of the glow plans every session but stacks anew, a frame for each step of the clock, each sweep the setting's way, and a change to another option leaves the plans be"
else
  fail "the plans of sessions 1, 2 and stacks (frames, ways), as the way became out, then in, then as another option changed, were
$planned
expected
$expected"
fi

# The sweeps as an attached client draws them, on their own: rightwards at
# 20 cells a second, a sweep every 14 steps (1.4 s), sampled every 50 ms for
# 4 s, longer than two of them, from 0.5 s on from the attach, which comes to
# the session as a switch does and so plans it anew (below). The cells of
# each sample are those of a frame (above), the muted parts as they are; the
# frames of the band go forward, a sweep at a time, the line still between
# two; and the samples catch the band at three of its five frames or more,
# and the line still. Prints sweeps, or the cells of the samples, one change
# a line.
sweeps=$(
  PATH=$tools
  serve select-window -t =1:2 \; set-hook -g client-attached 'wait-for -S attached'
  tmux set -g @glow_way right \; set -g @glow_speed_min 20 \; set -g @glow_speed_max 20 \; \
    set -g @glow_gap_min 14 \; set -g @glow_gap_max 14
  sleep 0.5
  @plainTmux@/bin/tmux -L term -f /dev/null new-session -d -x 100 -y 5 'env -u TMUX tmux -u -T RGB attach -t =1'
  timeout 10 tmux wait-for attached
  sleep 0.5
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
  ok "an attached client draws the glow's sweeps on their own, a frame at a time and a sweep at a time with the line still between, the other windows' parts left as they are"
else
  fail "the line under windows a, bb and c, sampled on an attached client for 4 s, one change a line (m muted, - full color, + edge, # middle), was
$sweeps"
fi

# A switch, as a client makes one: the hook has tmux-tools plan the session
# anew, a sweep starting at once, and it comes under window 2's part with its
# light on the part from its first frame. Rightwards at 20 cells a second, a
# sweep every 10 minutes, so that no other comes in the way. Sampled every
# 30 ms from the switch for 1.5 s: the part's cells, one change a line, show
# the band within 0.5 s, its light on the part (the band's second frame, or
# its third where tmux-tools took a step to write the plan), then go forward
# to the line still. Prints swept, or what was seen.
switched=$(
  PATH=$tools
  serve set-hook -g client-attached 'wait-for -S attached'
  tmux set -g @glow_way right \; set -g @glow_speed_min 20 \; set -g @glow_speed_max 20 \; \
    set -g @glow_gap_min 6000 \; set -g @glow_gap_max 6000
  sleep 0.5
  @plainTmux@/bin/tmux -L term -f /dev/null new-session -d -x 100 -y 5 'env -u TMUX tmux -u -T RGB attach -t =1'
  timeout 10 tmux wait-for attached
  sleep 1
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
  ok "a switch to a window sweeps under it at once, its light on the part from the first frame"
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

# And the glow, drawn every 100 ms, reads the part's width, the dear one, and
# its frame once a frame (@glow), and the templates the numbers go on to read
# neither: @glow names @glow_width and @glow_plan once each, and @glow_pick
# and @glow_s neither.
read=$(
  fresh
  tmux start-server \; show -gv @glow \; show -gv @glow_pick \; show -gv @glow_s \; kill-server 2>/dev/null
) || true
read=$(printf '%s\n' "$read" | awk '{ print gsub(/@glow_width/, "&") gsub(/@glow_plan/, "&") }' | paste -sd' ' -)
if [ "$read" = "11 00 00" ]; then
  ok "the glow, drawn every 100 ms, reads the part's width and its frame once a frame"
else
  fail "how often @glow, then @glow_pick and @glow_s name @glow_width and @glow_plan are '$read', expected '11 00 00'"
fi
