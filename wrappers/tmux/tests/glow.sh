# shellcheck shell=bash
# A template: Nix fills in each @…@ with a store path, as its
# passthru.tests entry in ../default.nix gives them, before the check runs
# this file.
#
# The glow (tools/status.conf, @glow): lighter ─ between two half-lit ones
# that run along the current window's part of the line under the window
# list, two cells a step of 100 ms (@glow_speed), the light two cells wide,
# from where its first edge comes onto the part to where its last one leaves
# it, then rest 30 steps (@glow_rest). First each step, the clock pinned
# (@glow_clock), as display -p expands the line; then the clock running, as
# an attached client draws it. The smoke test (../default.nix) checks the
# glow's colors against @colors, and the line's colors and place under the
# list.

PATH=@tmux@/bin:$PATH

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

# Each step of the sweep, under the current window, as tmux expands the line
# with the clock pinned: window 2 between the other two, its part six cells,
# so a cycle of 6 / 2 + 2 steps of sweep and 30 of rest; window 1, its part
# four cells after the space the line starts with; window 3, four cells
# before the space it ends with; and window 2 again with no session color, in
# the bar's grey, whose glow is the grey's. Then the light one cell wide and a
# cell a step, with 18 steps of rest: a cycle of 6 + 2 + 18 steps. Then a part
# of seven cells, whose light leaves it one cell wide. Each line is the
# current window's number, the step and the cells in brackets. -u: the build
# has no UTF-8 locale, and tmux would print each ─ as _.
steps=$(
  serve select-window -t =1:2
  step() {
    tmux set -g @glow_clock "$2" \; select-window -t "=1:$1"
    printf '%s %s [%s]\n' "$1" "$2" "$(tmux -u display -p -t =1: '#{E:status-format[1]}' | cells)"
  }
  for q in 0 1 2 3 4 5 34 35; do step 2 "$q"; done
  for q in 0 1 2 3 4 33 34; do step 1 "$q"; done
  for q in 1 2 3; do step 3 "$q"; done
  tmux set -u -t =1: @color
  step 2 2
  tmux set -t =1: @color '#90b7ff' \; set -g @glow_speed 1 \; set -g @glow_rest 18
  for q in 0 1 2 3 4 5 6 7 8 25 26; do step 2 "$q"; done
  tmux set -g @glow_speed 2 \; set -g @glow_rest 30 \; rename-window -t =1:2 bbb
  for q in 3 4 5 34 35; do step 2 "$q"; done
  tmux kill-server
) || true
expected=$(
  cat <<'EOF'
2 0 [ mmmm+-----mmmm ]
2 1 [ mmmm##+---mmmm ]
2 2 [ mmmm-+##+-mmmm ]
2 3 [ mmmm---+##mmmm ]
2 4 [ mmmm-----+mmmm ]
2 5 [ mmmm------mmmm ]
2 34 [ mmmm------mmmm ]
2 35 [ mmmm+-----mmmm ]
1 0 [ +---mmmmmmmmmm ]
1 1 [ ##+-mmmmmmmmmm ]
1 2 [ -+##mmmmmmmmmm ]
1 3 [ ---+mmmmmmmmmm ]
1 4 [ ----mmmmmmmmmm ]
1 33 [ ----mmmmmmmmmm ]
1 34 [ +---mmmmmmmmmm ]
3 1 [ mmmmmmmmmm##+- ]
3 2 [ mmmmmmmmmm-+## ]
3 3 [ mmmmmmmmmm---+ ]
2 2 [ mmmm-+##+-mmmm ]
2 0 [ mmmm+-----mmmm ]
2 1 [ mmmm#+----mmmm ]
2 2 [ mmmm+#+---mmmm ]
2 3 [ mmmm-+#+--mmmm ]
2 4 [ mmmm--+#+-mmmm ]
2 5 [ mmmm---+#+mmmm ]
2 6 [ mmmm----+#mmmm ]
2 7 [ mmmm-----+mmmm ]
2 8 [ mmmm------mmmm ]
2 25 [ mmmm------mmmm ]
2 26 [ mmmm+-----mmmm ]
2 3 [ mmmm---+##+mmmm ]
2 4 [ mmmm-----+#mmmm ]
2 5 [ mmmm-------mmmm ]
2 34 [ mmmm-------mmmm ]
2 35 [ mmmm+------mmmm ]
EOF
)
if [ "$steps" = "$expected" ]; then
  ok "the glow runs along the current window's part of the line, lighter ─ between two half-lit ones, two cells a step, the light two cells wide, from where its first edge comes on to where its last leaves, then rests until the cycle of half the part's width, 2 and 30 steps comes round, over the ─ alone, under the first, a middle and the last window, in the bar's grey for a session with no color; a cell a step, the light a cell wide, with @glow_speed 1"
else
  fail "the line under windows a, bb and c, the current one's number and the step, then the cells in brackets (m muted, - full color, + edge, # middle), were
$steps
expected
$expected"
fi

# The clock running, as an attached client draws the line, sampled every
# 50 ms for 4 s, the rest cut to 9 steps so that that is longer than two
# cycles of 1.4 s: the cells of each sample are
# those of a step (above), the muted parts as they are; the steps of the band
# go forward, a sweep at a time, the rest between two; and the samples catch
# the band at three of its five steps or more, and the rest. Prints sweeps, or
# the cells of the samples, one change a line.
sweeps=$(
  serve select-window -t =1:2 \; set -g @glow_rest 9 \; set-hook -g client-attached 'wait-for -S attached'
  @plainTmux@/bin/tmux -L term -f /dev/null new-session -d -x 100 -y 5 'env -u TMUX tmux -u -T RGB attach -t =1'
  timeout 10 tmux wait-for attached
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
