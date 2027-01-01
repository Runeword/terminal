{
  pkgs,
  files,
  permeance,
  zsh,
  # What the tools do outside tmux, a subcommand each
  # (packages/tmux-boost.nix), the stack's steps and headers among them.
  tmuxBoost,
}:

let
  inherit (pkgs) lib;
  config = files.mkConfig "tmux-config" [
    ".config/tmux/tmux.conf"
    # One file per tool, which tmux.conf sources from beside it.
    ".config/tmux/tools/copy.conf"
    ".config/tmux/tools/sessions.conf"
    ".config/tmux/tools/windows.conf"
    ".config/tmux/tools/labels.conf"
    ".config/tmux/tools/stacks.conf"
    ".config/tmux/tools/titles.conf"
    ".config/tmux/tools/search.conf"
    ".config/tmux/tools/status.conf"
    ".config/tmux/scripts/toggle-pane.sh"
    ".config/tmux/scripts/pane-search.sh"
    # Bound in tmux.conf on a currently-commented M-b — bundled so the binding
    # resolves in bundled mode, not just under $TERMINAL_ROOT.
    ".config/tmux/scripts/watch-build.sh"
    # tmux-resurrect plugin tree, supplied by nixpkgs instead of vendored
    # or fetched at runtime via TPM. tmux.conf references its scripts via
    # $NIX_OUT_TMUX/.config/tmux/plugins/resurrect/...
    {
      source = "${pkgs.tmuxPlugins.resurrect}/share/tmux-plugins/resurrect";
      target = ".config/tmux/plugins/resurrect";
    }
  ];
  # For the smoke test's zsh check: reads `bindkey -M emacs` and prints each
  # key zsh's emacs keymap binds as tmux names it, with the widgets on it:
  # <key><TAB><widget>[, <widget>…]. A sequence of several keys (^X^B) counts
  # as its first key, the one a root binding would take. A key it can't name
  # fails it, so a new kind of default can't slip by.
  zshKeys = pkgs.writeText "zsh-keys.awk" ''
    function bad(s) {
      printf "zsh key %s: no tmux name for it\n", s > "/dev/stderr"
      failed = 1
      return ""
    }
    # bindkey's quoting undone: \" \$ \\ and the like stand for the character.
    function unquote(s,    out, i, c) {
      out = ""
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (c == "\\") c = substr(s, ++i, 1)
        out = out c
      }
      return out
    }
    # ^<c>
    function ctrl(c) {
      if (c == "@") return "C-Space"
      if (c == "I") return "Tab"
      if (c == "M") return "Enter"
      if (c == "[") return "Escape"
      if (c == "?") return "BSpace"
      return "C-" tolower(c)
    }
    # A terminal key after its ^[, O<x> or [<params><x>, with xterm's
    # modifiers: [1;<m><x> and [<n>;<m>~, m - 1 summing 1 Shift, 2 Meta and
    # 4 Ctrl.
    function term(r,    p, x, n, m, name) {
      p = substr(r, 2, length(r) - 2)
      x = substr(r, length(r))
      n = p
      m = 1
      if (index(p, ";")) {
        n = substr(p, 1, index(p, ";") - 1)
        m = substr(p, index(p, ";") + 1)
      }
      if (x == "~") {
        if (n == 200) return "" # bracketed paste, not a key
        if (n == 1 || n == 7) name = "Home"
        else if (n == 2) name = "IC"
        else if (n == 3) name = "DC"
        else if (n == 4 || n == 8) name = "End"
        else if (n == 5) name = "PPage"
        else if (n == 6) name = "NPage"
      } else if (n == "" || n == 1) {
        if (x == "A") name = "Up"
        else if (x == "B") name = "Down"
        else if (x == "C") name = "Right"
        else if (x == "D") name = "Left"
        else if (x == "H") name = "Home"
        else if (x == "F") name = "End"
      }
      if (name == "" || m !~ /^[1-8]$/) return bad("^[" r)
      m--
      return (m >= 4 ? "C-" : "") (m % 4 >= 2 ? "M-" : "") (m % 2 ? "S-" : "") name
    }
    function key(s,    r) {
      if (s ~ /^\^\[./) {
        r = substr(s, 3)
        if (r ~ /^[[O]./) return term(r)
        if (r ~ /^\^.$/) {
          r = ctrl(substr(r, 2))
          return r ~ /^C-/ ? "C-M-" substr(r, 3) : "M-" r
        }
        if (r == " ") return "M-Space"
        if (length(r) == 1) return "M-" r
        return bad(s)
      }
      if (s ~ /^\^./) return ctrl(substr(s, 2, 1))
      return bad(s)
    }
    {
      if (!match($0, /^"([^"\\]|\\.)*"/)) {
        bad($0)
        next
      }
      s = substr($0, 2, RLENGTH - 2)
      rest = substr($0, RLENGTH + 1)
      # A range, "<from>"-"<to>" <widget>: the printable and 8-bit characters.
      if (rest ~ /^-"/) {
        if (rest !~ / self-insert$/) bad($0)
        next
      }
      widget = substr(rest, 2)
      if (widget == "self-insert") next
      k = key(unquote(s))
      if (k == "") next
      if (!(k in widgets)) {
        keys[++count] = k
        widgets[k] = widget
      } else if (index(", " widgets[k] ", ", ", " widget ", ") == 0) {
        widgets[k] = widgets[k] ", " widget
      }
    }
    END {
      for (j = 1; j <= count; j++) print keys[j] "\t" widgets[keys[j]]
      exit failed
    }
  '';
  # Makes the colors tmux.conf takes from @colors, which tmux can't compute:
  # reads the palette, one #rrggbb per line with the bar's grey last, and
  # prints the tmux.conf lines that set them. First the frames of the
  # breathing * (@claude_breath): @breath<n> for the n-th color, @breath0 for
  # the grey, and @claude_breath, which picks a session's by its @color. Each
  # color has 24 frames, 100 ms each: the color, faded on a cosine to 40% and
  # back. Then @color_muted, the color of the line under the window list but
  # under the current window, which picks a session's by its @color too, the
  # grey's for one with none: the color as Alacritty draws dim text, each
  # channel at 66% (dim, below), with the chroma that leaves cut to half
  # (chroma), in OKLab, its lightness kept: greyer, not only darker. Then the
  # glow's (status-format[1]), picked the same way: @color_glow0, the line's
  # own color, the session's or the grey, and @color_glow1 to 10 (levels), a
  # tenth to all of the light of a sweep's band, the color taken half the way
  # to white in OKLab (glow), its lightness and its chroma alike, about as
  # much lighter as the shimmer of Claude's spinner is than its orange: the
  # light of a pulse, each tenth, and of a sweep's band, all of it in the
  # middle and half either side; and @color_dim1 to 10, a pulse's shadow, the
  # color a tenth to all of the way to its muted one, in OKLab. The smoke test
  # checks tmux.conf's against it.
  paletteColors = pkgs.writeText "tmux-palette.awk" ''
    function hex(s,    v, i) {
      v = 0
      s = tolower(s)
      for (i = 1; i <= length(s); i++) v = v * 16 + index("0123456789abcdef", substr(s, i, 1)) - 1
      return v
    }
    # An sRGB channel, 0 to 255, as linear light, 0 to 1; and back, rounded
    # and kept in range.
    function linear(v) {
      v /= 255
      return v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ^ 2.4
    }
    function encode(v) {
      v = v <= 0.0031308 ? 12.92 * v : 1.055 * v ^ (1 / 2.4) - 0.055
      v = int(v * 255 + 0.5)
      return v < 0 ? 0 : v > 255 ? 255 : v
    }
    function cbrt(v) { return v > 0 ? exp(log(v) / 3) : 0 }
    # The channels r, g and b, 0 to 255, in OKLab (Björn Ottosson's
    # matrices): its L, a and b in L, A and B.
    function oklab(r, g, b,    l, m, s) {
      r = linear(r)
      g = linear(g)
      b = linear(b)
      l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
      m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
      s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
      L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
      A = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
      B = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    }
    # And back: the color at OKLab L, a and b, as #rrggbb.
    function rgb(L, a, b,    l, m, s) {
      l = (L + 0.3963377774 * a + 0.2158037573 * b) ^ 3
      m = (L - 0.1055613458 * a - 0.0638541728 * b) ^ 3
      s = (L - 0.0894841775 * a - 1.2914855480 * b) ^ 3
      return sprintf("#%02x%02x%02x", encode(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s), encode(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s), encode(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))
    }
    # c at dim in each channel, then in OKLab with its a and b, its chroma,
    # at chroma and its L kept.
    function muted(c) {
      oklab(hex(substr(c, 2, 2)) * dim, hex(substr(c, 4, 2)) * dim, hex(substr(c, 6, 2)) * dim)
      return rgb(L, A * chroma, B * chroma)
    }
    # c taken the fraction t of the way to white in OKLab: its L that much
    # nearer 1, its a and b that much nearer 0.
    function lifted(c, t) {
      oklab(hex(substr(c, 2, 2)), hex(substr(c, 4, 2)), hex(substr(c, 6, 2)))
      return rgb(L + (1 - L) * t, A * (1 - t), B * (1 - t))
    }
    # c taken the fraction t of the way to its muted color (muted, above) in
    # OKLab: its L, a and b that much nearer the muted color's.
    function shaded(c, t,    l0, a0, b0) {
      oklab(hex(substr(c, 2, 2)), hex(substr(c, 4, 2)), hex(substr(c, 6, 2)))
      l0 = L; a0 = A; b0 = B
      oklab(hex(substr(c, 2, 2)) * dim, hex(substr(c, 4, 2)) * dim, hex(substr(c, 6, 2)) * dim)
      return rgb(l0 + (L - l0) * t, a0 + (A * chroma - a0) * t, b0 + (B * chroma - b0) * t)
    }
    # The color c made by f: "muted", or "lifted" or "shaded" by t.
    function made(f, c, t) { return f == "muted" ? muted(c) : f == "shaded" ? shaded(c, t) : lifted(c, t) }
    # The format that picks a session's color made by f (made, above) by its
    # @color: the last color's, the grey's, for a session with none of the
    # others.
    function picker(f, t,    s, j) {
      s = made(f, c[NR], t)
      for (j = NR - 1; j >= 1; j--) s = sprintf("#{?#{==:#{@color},%s},%s,%s}", c[j], made(f, c[j], t), s)
      return s
    }
    BEGIN { pi = atan2(0, -1); n = 24; lo = 0.4; dim = 0.66; chroma = 0.5; glow = 0.5; levels = 10 }
    { c[NR] = $1 }
    END {
      for (j = 1; j <= NR; j++) {
        r = hex(substr(c[j], 2, 2)); g = hex(substr(c[j], 4, 2)); b = hex(substr(c[j], 6, 2))
        frames = ""
        for (k = 0; k < n; k++) {
          f = lo + (1 - lo) * (1 + cos(2 * pi * k / n)) / 2
          frames = frames (k ? "," : "") sprintf("#[fg=#%02x%02x%02x]*", int(r * f + 0.5), int(g * f + 0.5), int(b * f + 0.5))
        }
        printf "set -g @breath%d '#{A:%s}'\n", j < NR ? j : 0, frames
      }
      chain = "#{E:@breath0}"
      for (j = NR - 1; j >= 1; j--) chain = sprintf("#{?#{==:#{@color},%s},#{E:@breath%d},%s}", c[j], j, chain)
      printf "set -g @claude_breath '%s'\n", chain
      printf "set -g @color_muted '%s'\n", picker("muted")
      printf "set -g @color_glow0 '#{?@color,#{@color},%s}'\n", c[NR]
      for (k = 1; k <= levels; k++) printf "set -g @color_glow%d '%s'\n", k, picker("lifted", glow * k / levels)
      for (k = 1; k <= levels; k++) printf "set -g @color_dim%d '%s'\n", k, picker("shaded", k / levels)
    }
  '';
  # A test too big for a Nix string, beside the smoke one: tests/<name>.sh, a
  # template, as zsh's topics are (../zsh/default.nix), whose @…@ placeholders
  # replaceVars fills in with the store paths given, exactly those, since it
  # fails on a placeholder left unfilled and on a path the file doesn't use.
  # Its check is tmux-<name>.
  topic =
    name:
    { description, replacements }:
    permeance.tests.mkSmoke {
      name = "tmux-${name}";
      inherit description;
      script = ". ${pkgs.replaceVars (./tests + "/${name}.sh") replacements}";
    };
  # The labeller the windows test runs (packages/tmux-session-name), built
  # without its model: a model call fails at once rather than run for a
  # minute, and the check doesn't need the model's 1.3 GB.
  tmuxSessionName = (import ../../packages/tmux-session-name { inherit pkgs; }).overrideAttrs {
    ldflags = [ ];
  };
  # The pane search behind Alt+? (scripts/pane-search.sh), with its model and
  # the daemon its first query starts (packages/tmux-pane-search).
  tmuxPaneSearch = import ../../packages/tmux-pane-search { inherit pkgs; };
  # The programs tmux.conf and its scripts start by name, which the launcher
  # puts first on the PATH of the tmux it starts (pathPrefix), and so of its
  # server, every pane and every run-shell job, whatever terminal or shell
  # starts it: this tmux itself (out/bin), which the scripts and tmux-boost
  # call, and which has to be the server's own version; the tools' steps
  # (tmux-boost, and tmux-stack); the pane search (tmux-pane-search); the AI labeller, given; fzf, for
  # the pickers and the pane search; bash, for
  # the resurrect plugin; the GNU tools the scripts are tested with; and on
  # Linux xdg-open, to open a link (macOS's open is the system's). So tmux
  # runs the same in any terminal, kitty as Alacritty, rather than finding
  # them on the terminal's PATH.
  helpers =
    labeller:
    [
      "${permeance.out}/bin"
      tmuxBoost
      tmuxPaneSearch
      labeller
      pkgs.fzf
      pkgs.bash
      pkgs.coreutils
      pkgs.gawk
      pkgs.gnugrep
      pkgs.gnused
    ]
    ++ pkgs.lib.optionals pkgs.stdenv.hostPlatform.isLinux [ pkgs.xdg-utils ];
  launcher =
    pathPrefix:
    permeance.installLauncher {
      binName = "tmux";
      compiled = true;
      staticEnv = {
        TMUX_SHELL = "${zsh}/bin/zsh";
        NIX_OUT_TMUX = permeance.out;
      };
      inherit pathPrefix;
      flags = [
        "-f"
        "${permeance.root}/.config/tmux/tmux.conf"
      ];
    };
  paths = [
    pkgs.tmux
    config
    (pkgs.writeTextDir "share/tmux/kitty.conf" keys.kitty)
  ];
  # The keys this tmux wants from a terminal (keys.nix).
  keys = import ./keys.nix { inherit (pkgs) lib; };
  # Loads a kitty.conf as kitty does and says whether every map in it is the
  # one kitty runs for its key: kitty runs a key's last map, a later one
  # winning over its own shortcut for the key (keys.py, matching_key_actions).
  kittyCheck = pkgs.writeText "kitty-keys-check.py" ''
    import sys
    from kitty.config import load_config
    from kitty.options.utils import parse_shortcut
    path = sys.argv[1]
    keymap = load_config(path).keyboard_modes[""].keymap
    maps, lost = 0, []
    for line in open(path):
        if line.startswith("map "):
            maps += 1
            _, shortcut, action = line.rstrip("\n").split(" ", 2)
            defs = keymap.get(parse_shortcut(shortcut), [])
            if not defs or defs[-1].definition != action:
                lost.append(shortcut)
    print("every map wins" if maps and not lost else f"{maps} maps, lost: {lost}")
  '';
  # The tmux the tests run: this one without the helpers. A pane a tmux
  # client makes (split-window from a step, say) takes that client's
  # environment, whose PATH the launcher starts with the helpers, so they
  # would come before the stand-ins the tests put first on the server's PATH:
  # a tmux that counts or slows the header's calls, an xdg-open that records,
  # an fzf that picks. The tests put the real ones on the PATH themselves, the
  # labeller without its model, which would take 1.3 GB and a minute a call on
  # every session and window switch; the self-contained test checks the
  # helpers.
  tested = pkgs.symlinkJoin {
    name = "tmux-with-config";
    inherit paths;
    postBuild = launcher [ ];
  };
  self = pkgs.symlinkJoin {
    name = "tmux-with-config";
    inherit paths;
    postBuild = launcher (helpers (import ../../packages/tmux-session-name { inherit pkgs; }));
    passthru.keys = keys;
    passthru.tests.windows = topic "windows" {
      description = "Each window key, typed into an attached client as Alacritty sends it, does what tmux.conf says: Ctrl+<n> goes to window <n> or back where the client came from, Alt+<n> to session <n> or back where the client came from, the next and previous window keys go round, the move keys carry the window one place or to window <n>, the client following it, Ctrl+Shift+<n> flashing it for its whole quarter of a second, the timer of a key pressed before it ending only that key's flash, M-t opens a window after the current one in the pane's directory, M-n opens a session between the client's and the next one, the sessions after it moving one number up, or after the last from a session without a number, M-w and M-W close a pane, a window or a session and go to the next or previous one, the numbers closing up, the session moves go round and close the session a window leaves empty, the picker takes the client to each window its cursor goes to, a click on the bar goes to the nearer window, and a window shows the labeller's name for it in place of its program's, which it shows cut to 6 characters while it has none";
      replacements = {
        tmux = tested;
        plainTmux = pkgs.tmux;
        inherit (pkgs) fzf;
        inherit tmuxSessionName tmuxBoost;
      };
    };
    passthru.tests.pane-search = topic "pane-search" {
      description = "The pane search, with its model: the daemon its first query starts ranks the panes by the words of their titles and output, a word half typed and words they only mean included, and lands on the line that matched; Alt+?, typed into an attached client as Alacritty sends it, then the words and Enter, lands on the line of the pane they mean, in copy mode, and logs the pick; and the daemon ends with its tmux server";
      replacements = {
        tmux = tested;
        plainTmux = pkgs.tmux;
        inherit (pkgs) fzf;
        inherit tmuxPaneSearch tmuxBoost;
      };
    };
    passthru.tests.sessions = topic "sessions" {
      description = "The formats the session keys run on, expanded without a client in each session of a case: the next and previous session by number, round from the last to the first, a session without a number left out, how many sessions have a number, the number after the last and whether it is free, the number M-n gives a new session, the one after the session's own, or after the last from a session without a number, and the commands that close a session, carry a window to the end of another or under its own number there, mark a session's last window for the session-closed hook, and open a session, the sessions from its number on moving one number up when one has it";
      replacements = {
        tmux = tested;
      };
    };
    passthru.tests.stacks = topic "stacks" {
      description = "The stacks: tmux opens the pane below on Alt+H, in three tmux calls, into a stack unless its column holds panes side by side, from a zoomed pane too, in one step that shows the new pane only where it stays, with its session's environment, in the directory of the pane it is pressed in, goes to the next and previous pane on Ctrl+Tab and Ctrl+Shift+Tab, through a stack's panes in tmux alone, waiting on no lock, as a click on a header's title and M-w/M-W in a stack do, and resizes no pane as it switches, nor takes a working Claude's mark off the bar for a redraw as it folds the Claude away, opens the next pane in the place of one that closes, on its own or by M-w, in the redraw that drops it, a stack left with one pane ending in it too, with no error over the bar, stacks a column's panes on Alt+Shift+Z, in two tmux calls, the focused one open under a list of the stack's titles, its own on the middle line, the last with two, the previous pane's right above it and the next pane's right under it, so that Ctrl+Tab goes down the list as down a column, each a plain line led by its pane's number in the stack, which a click opens, the border under the list in the focus colour and no empty row at the window's bottom, the folded panes waiting in a session of their own that the session keys leave out, the list drawn again, once, for every change to its stack and for none to another's, those that come while it draws included, each draw one tmux call, a header leaving no wait behind as it ends, and unstacks them again, in two calls too, a header that goes after its stack was taken apart leaving the window's panes as they are, the steps that change a stack taking turns on a lock that one which dies leaves to the others at once, the steps and headers running in Go (tmux-boost stack)";
      replacements = {
        tmux = tested;
        plainTmux = pkgs.tmux;
        inherit (pkgs) bash;
        utilLinux = pkgs.lib.getBin pkgs.util-linux;
        inherit tmuxBoost;
      };
    };
    passthru.tests.glow = topic "glow" {
      description = "The glow under the current window, which tmux-boost plans and tmux draws: each frame of a session's plan draws the current window's part of the line under the window list still, or lit about its middle in tenths of the light, its ends in shadow, a pulse's, a half too long cut to the part about the middle, or lighter ─ between two half-lit ones along it, a sweep's, rightwards, leftwards, mirrored, outwards, a light from the part's middle to each end, or inwards, a light from each end to the middle, over the ─ alone, under the first, a middle and the last window, a part of odd width included, in the bar's grey for a session with no color, the line still for a still frame or anything that is no frame; a change to a pulse's or a rest's setting plans every session but stacks anew, pulses alone, as long as the setting says, and a change to the switch's sweep or to another option leaves the plans be; an attached client draws the pulses, light out of the part's middle, the same either side and no lighter further out, brightening with its ends in shadow, then gone, the line still between two, the other windows' parts left as they are, and a switch to a window, through the hook and tmux-boost, stills the line and sweeps under it at once, its light on the part from the first frame, the plan keeping no sweep once it is over, and the current window's new label or name plans the glow anew, another window's does not; and the bar, drawn every 100 ms, measures the widths its label and pad are laid out from once a place it draws them, and the glow reads its frame once a frame and the part's width for a sweep's or a pulse's frame alone";
      replacements = {
        tmux = tested;
        plainTmux = pkgs.tmux;
        inherit tmuxBoost;
      };
    };
    passthru.tests.kitty = permeance.tests.mkSmoke {
      name = "tmux-kitty";
      description = "kitty loads the key include this tmux ships (share/tmux/kitty.conf, from keys.nix) as written, and runs each of its maps for its key, over kitty's own shortcut for it";
      script = ''
        said=$(${pkgs.kitty}/bin/kitty +runpy "import runpy, sys; sys.argv = ['check', '${tested}/share/tmux/kitty.conf']; runpy.run_path('${kittyCheck}', run_name='__main__')" 2>&1) || true
        case $said in
          *"every map wins"*) ok "kitty sends what the key table says for each key of the include, over its own shortcuts" ;;
          *) fail "kitty and the include: $said" ;;
        esac
      '';
    };
    passthru.tests.shellcheck = pkgs.testers.shellcheck {
      name = "tmux-tests";
      src = ./tests;
    };
    passthru.tests.smoke = permeance.tests.mkSmoke {
      name = "tmux";
      description = "Verify tmux config loads without errors, uses the zsh wrapper, enables resurrect pane-content capture, turns passthrough off, copies through tmux-boost copy dedent, one paste buffer per copy without the indentation its lines share on screen, opens the link under the copy-mode cursor on Ctrl+Enter, searches the text of every pane, scrollback and folded panes included, on Alt+/ and goes to the line picked, in copy mode, centred and marked, takes none of zsh's default keys but those it means to, reorders windows by dragging their status-bar name, renders sessions sorted-by-number so they can be dragged to reorder too, picks the nearer name when a click on the bar falls between two, keeps M-t's window after the current one in a full session by pushing the session's last window into a new session next to it, moves a window to another session without leaving a gap in the window numbers of the one it left, moves the current pane to window <n> on Ctrl+Alt+<n> as Alacritty sends it, beside that window's active pane, the client following it, a stack's open pane leaving its stack, and with no window <n> to a new window after the last, closes the session numbers up to 1..N even from a session 0, gives each session a color of its own, which a thin line under the window list is drawn in, muted, greyer as well as darker, but under the current window and the spaces at its ends, where a glow runs along it on a switch and glows out of its middle now and then, its ends in shadow, in lighter and darker colors made from the session's, shows the current session's AI label three spaces after the session numbers, the window list staying centred as if alone, goes to the next and previous session by number and lands a client whose session closes on the one before it by number, shows each window's AI name of one to three words in place of its program, the names and the session's label made on session and window switches, the label also set with M-N, marks the windows and sessions whose Claude is working, each mark breathing in its session's color, the current window's and your session's too, puts a pane's title back when a Kitty graphics query takes its place, keeping titles where setting them redraws no client and dropping those of the panes that are gone as a new one comes, draws popups on the terminal's background, tells tmux that Alacritty and kitty take synchronized updates, and brings the programs its config starts on its own PATH, from a PATH that has none of them";
      script = ''
        # Each $(…) below runs its tmux server in a socket directory of its
        # own (fresh): kill-server returns before the server has exited, and a
        # server on its way out drops the clients that reach it, so a server
        # started on the same socket right after could lose its commands.
        fresh() { TMUX_TMPDIR=$(mktemp -d) && export TMUX_TMPDIR; }

        # The tmux under test brings what its config starts, tmux-boost among
        # it, on the PATH of every server it starts (helpers); a step run from
        # this shell, outside a server, finds it here.
        PATH=${tmuxBoost}/bin:$PATH

        # No explicit -f — let the launcher's flags = [ "-f" "''${permeance.root}/.config/tmux/tmux.conf" ]
        # provide it, so the smoke exercises the launcher's flag routing. start-server
        # exits 0 and prints nothing even when that load fails: tmux keeps its parse
        # and command errors until the next source-file prints them, so source
        # /dev/null.
        if err=$(fresh; ${tested}/bin/tmux start-server \; source-file /dev/null \; kill-server 2>&1) && [ -z "$err" ]; then
          ok "tmux.conf loads without errors (via launcher -f routing)"
        else
          fail "tmux.conf: ''${err:-tmux exited non-zero}"
        fi

        tmux_shell=$(fresh; ${tested}/bin/tmux start-server \; show-option -gv default-shell \; kill-server 2>/dev/null)
        if [ "$tmux_shell" = "${zsh}/bin/zsh" ]; then
          ok "default-shell is zsh wrapper"
        else
          fail "default-shell is '$tmux_shell', expected '${zsh}/bin/zsh'"
        fi

        # The tmux the terminal and nix run .#tmux start brings what its
        # config and scripts start (helpers, above): started from a PATH that
        # holds none of them, as a terminal other than this one can give it,
        # its run-shell jobs find each in the store, its own tmux among them.
        # Its labeller's hooks are taken off first: this one has its model,
        # which takes 1.3 GB and a minute a call. The tests below run a tmux
        # without the helpers (tested), which they put on the PATH themselves.
        missing=$(
          fresh
          bare() { env -i HOME="$HOME" TMUX_TMPDIR="$TMUX_TMPDIR" PATH=/nonexistent ${self}/bin/tmux "$@"; }
          bare start-server \; set -s exit-empty off \; set-hook -gu client-session-changed \; set-hook -gu session-window-changed
          for c in tmux tmux-boost tmux-stack tmux-pane-search tmux-session-name fzf awk${pkgs.lib.optionalString pkgs.stdenv.hostPlatform.isLinux " xdg-open"}; do
            case $(bare run-shell "command -v $c") in
              /nix/store/*) ;;
              *) printf '%s ' "$c" ;;
            esac
          done
          bare kill-server
        ) || true
        if [ -z "$missing" ]; then
          ok "tmux brings the programs its config starts, from a PATH that has none of them"
        else
          fail "tmux started from a bare PATH found no $missing"
        fi

        cap=$(fresh; ${tested}/bin/tmux start-server \; show-option -gqv @resurrect-capture-pane-contents \; kill-server 2>/dev/null)
        if [ "$cap" = "on" ]; then
          ok "resurrect pane-content capture enabled"
        else
          fail "@resurrect-capture-pane-contents is '$cap', expected 'on'"
        fi

        # M-S/M-R call save.sh/restore.sh directly. resurrect.tmux only binds prefix
        # keys, unreachable with prefix None, and running it took most of every load.
        if grep -q '^[[:space:]]*run-shell.*resurrect\.tmux' ${tested}/.config/tmux/tmux.conf ${tested}/.config/tmux/tools/*.conf; then
          fail "tmux.conf or a tool runs resurrect.tmux at every load"
        else
          ok "tmux.conf and the tools load without running resurrect.tmux"
        fi

        # allow-passthrough is a pane option; its global default lives in the
        # window/pane table, so -gw (a plain -g comes back empty). Off: a pane
        # could otherwise pass an OSC 52 straight to the terminal and set the
        # clipboard, around set-clipboard external.
        passthrough=$(fresh; ${tested}/bin/tmux start-server \; show-options -gwv allow-passthrough \; kill-server 2>/dev/null)
        if [ "$passthrough" = "off" ]; then
          ok "panes can't pass escape sequences through to the terminal"
        else
          fail "allow-passthrough is '$passthrough', expected 'off'"
        fi

        # What one key does: its binding, read from its whole table (since tmux
        # 3.7 a list-keys that matches a single key shows it as a status message
        # instead of printing it), or, for a key that runs a tool's action
        # (run-shell -C '#{@<action>}', tools/*.conf), the commands the action
        # holds, which are those the key held itself before the actions.
        binding() {
          fresh
          bound=$(${tested}/bin/tmux start-server \; list-keys -T "$1" \; kill-server 2>/dev/null |
            while read -r _ _ _ key rest; do
              if [ "$key" = "$2" ]; then printf '%s\n' "$rest"; fi
            done)
          case $bound in
            'run-shell -C "#{@'*'}"')
              action=''${bound#'run-shell -C "#{@'}
              action=''${action%'}"'}
              fresh
              ${tested}/bin/tmux start-server \; show -gv "@$action" \; kill-server 2>/dev/null
              ;;
            *) printf '%s\n' "$bound" ;;
          esac
        }

        # Every copy goes through tmux-boost copy dedent. y, Y, Enter and a
        # mouse drag pass -CP, so the script's copy is the only paste buffer and
        # clipboard write, and the selection's corners; the copies left on
        # tmux's defaults reach it through copy-command.
        for key in y Y Enter MouseDragEnd1Pane; do
          copy=$(binding copy-mode-vi "$key")
          case "$copy" in
            *copy-pipe*-CP*"tmux-boost copy dedent"*selection_start_x*) ok "copy-mode-vi $key copies through tmux-boost copy dedent alone, with the selection's corners" ;;
            *) fail "copy-mode-vi $key is '$copy', expected a copy-pipe -CP through tmux-boost copy dedent with the selection's corners" ;;
          esac
        done
        cc=$(fresh; ${tested}/bin/tmux start-server \; show -sv copy-command \; kill-server 2>/dev/null)
        case "$cc" in
          *"tmux-boost copy dedent"*) ok "copy-command goes through tmux-boost copy dedent" ;;
          *) fail "copy-command is '$cc', expected tmux-boost copy dedent" ;;
        esac

        # copy dedent on lines a two-column margin indents: whole lines, a
        # selection that starts past the margin, forwards and backwards, a
        # rectangle, which leaves the margin out already, a copy without
        # corners, as copy-command makes, and one that starts mid-line.
        dedents=$(
          PATH=${tested}/bin:$PATH
          fresh
          tmux new-session -d sleep 60
          for c in '  a\n    b|0,0,6,1,0' 'a\n    b|2,0,6,1,0' 'a\n    b|6,1,2,0,0' 'a\n  b|2,0,6,1,1' '  a\n    b|' 'bar baz\nnext|4,0,3,1,0'; do
            printf '%b' "''${c%%|*}" | tmux-boost copy dedent "''${c#*|}"
            tmux show-buffer
            printf '/'
          done
          tmux kill-server
        ) || true
        if [ "$dedents" = "$(printf 'a\n  b/a\n  b/a\n  b/a\n  b/a\n  b/bar baz\nnext/')" ]; then
          ok "tmux-boost copy dedent drops the indentation the copied lines share on screen and keeps the rest"
        else
          fail "tmux-boost copy dedent made '$dedents' of the six cases"
        fi

        # y in copy mode, pressed through an attached client as C-Enter is
        # below, on a selection that starts past a two-column margin, where
        # back-to-indentation leaves the cursor: the copy is one paste buffer,
        # without the margin.
        yanked=$(
          PATH=${tested}/bin:$PATH
          fresh
          tmux start-server \; set -g default-shell "$(command -v sh)" \; \
            new-session -d -s 1 -x 30 -y 5 "printf '%s\n' '  w=/tmp/x' '  cp a b'; sleep 60" \; \
            set-hook -g client-attached 'wait-for -S attached'
          ${pkgs.tmux}/bin/tmux -L outer -f /dev/null new-session -d -x 30 -y 6 'env -u TMUX tmux attach -t =1'
          timeout 10 tmux wait-for attached
          client=$(tmux list-clients -F '#{client_name}')
          for _ in $(seq 50); do
            case $(tmux capture-pane -p -t =1:) in *'cp a b'*) break ;; esac
            sleep 0.1
          done
          tmux copy-mode -t =1: \; send-keys -X -t =1: history-top \; send-keys -X -t =1: back-to-indentation \; \
            send-keys -X -t =1: begin-selection \; send-keys -X -t =1: cursor-down \; send-keys -X -t =1: end-of-line
          tmux send-keys -K -c "$client" y
          for _ in $(seq 50); do
            [ -n "$(tmux list-buffers)" ] && break
            sleep 0.1
          done
          printf '%s/' "$(tmux list-buffers | wc -l)"
          tmux show-buffer
          ${pkgs.tmux}/bin/tmux -L outer kill-server
          tmux kill-server
        ) || true
        if [ "$yanked" = "$(printf '1/w=/tmp/x\ncp a b')" ]; then
          ok "y on a selection that starts past a two-column margin leaves one paste buffer, without the margin"
        else
          fail "y on a selection past a two-column margin left '$yanked', expected '1/' then 'w=/tmp/x' and 'cp a b' on two lines"
        fi

        # A name dragged along the bar moves to where the pointer is, and on
        # by columns of travel once the pointer strays below the bar. tmux 3.8
        # reports every move of a drag that starts on the bar where it started,
        # so while it lasts the labels name themselves in their click range
        # (@wrange, @srange). The mouse bytes are typed into a client hosted in
        # a pane of a config-less tmux server.
        drags=$(
          PATH=${tested}/bin:$PATH
          fresh
          tmux new-session -d -s 1 -n a sleep 60 \; set -g default-shell "$(command -v sh)" \; \
            new-window -d -t =1: -n b sleep 60 \; new-window -d -t =1: -n c sleep 60 \; \
            new-session -d -s 2 sleep 60 \; set-hook -g client-attached 'wait-for -S attached'
          ${pkgs.tmux}/bin/tmux -L outer -f /dev/null new-session -d -x 40 -y 6 'env -u TMUX tmux attach -t =1'
          timeout 10 tmux wait-for attached
          ev() { ${pkgs.tmux}/bin/tmux -L outer send-keys -H $(printf '\033[<%s;%s;%s%s' "$@" | od -An -tx1); }
          # until_ <want> <command…>: wait up to 5 s for the command to print <want>.
          until_() {
            want=$1
            shift
            for _ in $(seq 50); do
              [ "$("$@")" = "$want" ] && return
              sleep 0.1
            done
          }
          # to <col> <row> <want> <command…>: drag there until the command prints
          # <want>. A move that beats the redraw naming the labels is lost, so it
          # is sent again, a column over each time: tmux drops a move to where
          # the pointer already is.
          to() {
            col=$1 row=$2 want=$3
            shift 3
            for i in $(seq 50); do
              ev 32 $((col + i % 2)) "$row" M
              [ "$("$@")" = "$want" ] && return
              sleep 0.1
            done
          }
          bar() { ${pkgs.tmux}/bin/tmux -L outer capture-pane -p -S 0 -E 0; }
          drawn() { case "$(bar)" in *"3 c"*) echo yes ;; esac; }
          windows() { tmux list-windows -t "$1" -F '#W' | tr '\n' ' '; }
          until_ yes drawn
          b=$(bar)
          pre=''${b%%1 a*}
          a=$((''${#pre} + 3))
          pre=''${b%%3 c*}
          c=$((''${#pre} + 3))
          # Window a onto c along the bar: they swap. Then 4 columns (@wstep)
          # left below the bar: a moves one place left.
          ev 0 "$a" 1 M
          to "$c" 1 "c b a " windows =1:
          ev 32 "$c" 4 M
          to $((c - 4)) 4 "c a b " windows =1:
          ev 0 $((c - 4)) 4 m
          sleep 0.4 # a press within 0.3 s of the last is a second click
          # Session 1 onto 2 along the bar: they trade numbers.
          ev 0 1 1 M
          to 4 1 2 tmux list-clients -F '#S'
          ev 0 4 1 m
          until_ 0 tmux show -gv @sdrag
          tmux list-clients -F '#S'
          windows =2:
          # The outer server goes first, here and in the tests below: killing
          # the inner one first ends the client in the outer server's only
          # pane, and so the outer server, which a kill-server sent after that
          # may find gone ("no server running") or going ("server exited
          # unexpectedly").
          ${pkgs.tmux}/bin/tmux -L outer kill-server
          tmux kill-server
        ) || true
        drags=$(printf '%s\n' "$drags" | tr '\n' '|')
        if [ "$drags" = "2|c a b |" ]; then
          ok "a window or session name dragged along the bar, or below it, moves there"
        else
          fail "window a dragged onto c along the bar, then 4 columns left below it, and session 1 onto 2, left '$drags', expected '2|c a b |'"
        fi

        # A release over a pane that ends no status-bar drag is passed on to the
        # pane's program (nvim, fzf --mouse), as tmux does with nothing bound.
        release="$(binding root MouseUp1Pane) $(binding root MouseDragEnd1Pane)"
        case "$release" in
          *"} { send-keys -M }"*"} { send-keys -M }"*) ok "mouse releases outside a drag reach the pane" ;;
          *) fail "MouseUp1Pane / MouseDragEnd1Pane swallow the release: '$release'" ;;
        esac

        # Mouse handlers reset the drag flags only while one is set: setting any
        # option redraws every attached client in full, on every click.
        guarded='#{||:#{@wdrag},#{@sdrag}}" { set-option -g @wdrag 0'
        keys=$(fresh; ${tested}/bin/tmux start-server \; list-keys -T root \; kill-server 2>/dev/null)
        case "''${keys//"$guarded"/}" in
          "$keys" | *"@wdrag 0"*) fail "a mouse handler resets the drag flags outside a drag" ;;
          *) ok "mouse handlers reset the drag flags only during a drag" ;;
        esac

        # M-w/M-W close a pane, a window or a session in tmux alone: step, then
        # kill {last}, the one just left, or close the session, the client
        # going to the previous one first (@session_close). A session's last
        # window went through tmux.sh's shell.
        close="$(binding root M-w) $(binding root M-W)"
        case "$close" in
          *tmux.sh*) fail "M-w/M-W still close something through the shell: '$close'" ;;
          *"kill-pane -t "?"{last}"*"kill-window -t "?"{last}"*@session_close*"kill-pane -t "?"{last}"*"kill-window -t "?"{last}"*@session_close*) ok "M-w/M-W close panes, windows and sessions without a shell" ;;
          *) fail "M-w/M-W are '$close'" ;;
        esac

        # zsh's default keys (its emacs keymap as zsh -f has it, without
        # .zshrc's own bindings) that a root binding takes: tmux gets them
        # before the shell in the pane does. zshKeys names each as tmux does,
        # and tmux, binding them in a table of their own, prints them as it
        # prints the root table's. Taken on purpose, with the widget each
        # takes from zsh:
        #   M-0…M-9  session <n>         digit-argument
        #   M-?      pane search         which-command
        #   M-Enter  session picker      self-insert-unmeta (a newline)
        #   M-Tab    next session        self-insert-unmeta (a tab)
        #   M-h      pane below          run-help (Alt+Shift+H still runs it),
        #                                and .zshrc's Haiku explain on Alt+H
        #   M-n M-N  new session, label  history-search-forward
        #   M-q      detach              push-line
        #   M-S      resurrect save      spell-word (Alt+S still runs it)
        #   M-t      new window          transpose-words (Alt+Shift+T still runs it)
        #   M-w M-W  close               copy-region-as-kill
        # A key newly taken fails: move its binding, or add the key here with
        # the widget it takes. So does a key here that is no longer taken, so
        # that the list stays the keys zsh goes without, and that failure
        # says which side let go of it, tmux or zsh. A key newly taken can be
        # a new binding or, after a zsh upgrade, a new default, which the
        # check can't tell apart: it keeps no copy of zsh's earlier defaults.
        taken_on_purpose="M-0 M-1 M-2 M-3 M-4 M-5 M-6 M-7 M-8 M-9 M-? M-Enter M-N M-S M-Tab M-W M-h M-n M-q M-t M-w"
        if zsh_keys=$(env -i ${pkgs.zsh}/bin/zsh -f -c 'bindkey -M emacs' | awk -f ${zshKeys}) && [ -n "$zsh_keys" ]; then
          binds=()
          while IFS=$'\t' read -r key widgets; do
            binds+=(bind -T zsh "$key" display-message "$widgets" ';')
          done <<<"$zsh_keys"
          if listed=$(fresh; ${tested}/bin/tmux start-server \; "''${binds[@]}" list-keys -T zsh \; list-keys -T root \; kill-server 2>&1); then
            report=$(printf '%s\n' "$listed" | awk -v expected="$taken_on_purpose" '
              function add(s) { report = report (report == "" ? "" : "; ") s }
              $1 == "bind-key" {
                i = $2 == "-r" ? 3 : 2
                if ($(i + 1) == "zsh") {
                  w = $0
                  sub(/.* display-message /, "", w)
                  gsub(/^"|"$/, "", w)
                  zsh[$(i + 2)] = w
                } else if ($(i + 1) == "root") root[$(i + 2)] = 1
              }
              END {
                n = split(expected, e, " ")
                for (j = 1; j <= n; j++) {
                  k = e[j]
                  want[k] = 1
                  if (k in root && k in zsh) continue
                  if (k in zsh) add("tmux no longer binds " k)
                  else if (k in root) add("zsh no longer binds " k " by default")
                  else add("neither tmux nor zsh binds " k)
                }
                for (k in zsh) if (k in root && !(k in want)) add("tmux takes " k " from zsh (" zsh[k] ")")
                print report
              }')
            if [ -z "$report" ]; then
              ok "tmux's root bindings take none of zsh's default keys but $taken_on_purpose"
            else
              fail "tmux's root bindings and taken_on_purpose disagree: $report"
            fi
          else
            fail "tmux can't bind zsh's keys: $listed"
          fi
        else
          fail "zsh's default keys: bindkey printed none, or one zshKeys can't name (above)"
        fi

        # C-S-<n> with no window <n> moves the current window right after the
        # last one, rather than opening a new window at <n>. The binding is
        # tmux alone, so source its commands into a server: list-keys joins
        # them with \;, and a sourced line separates commands with a plain ;.
        swap=$(binding root C-S-9)
        order=$(
          PATH=${tested}/bin:$PATH
          fresh
          tmux new-session -d -s t -n a sleep 60 \; \
            new-window -d -n b sleep 60 \; new-window -d -n c sleep 60
          printf '%s\n' "$swap" | sed 's/ \\; / ; /g' | tmux source-file -
          tmux list-windows -F '#{window_index}#{window_name}#{?window_active,*,}' | tr '\n' ' '
          tmux kill-server
        ) || true
        if [ "$order" = "1b 2c 3a* " ]; then
          ok "C-S-<n> past the last window moves the current window after it"
        else
          fail "C-S-9 on window 1 of a, b, c left '$order', expected '1b 2c 3a* '"
        fi

        # M-t in a session with @wmax (4) windows still opens the window after
        # the current one, in the pressing pane's directory (# included: -c is
        # expanded as a format), and the windows after it shift one place
        # right: the session's last window moves to a new session next to it,
        # and the sessions after it move one number up. From the last window,
        # the new window moves there, and the client follows it.
        # M-t is pressed through an attached client's key table (send-keys -K,
        # which returns once the binding, run-shell included, has run), and the
        # pane of a second, config-less tmux server is the terminal that client
        # needs (a client-attached hook signals it is attached; that pane
        # inherits the fresh directory, so its attach finds the first server).
        # list-clients reads where the client is: display-message -c expands
        # its format for the newest session. New windows run sh, so that is
        # their name.
        overflow=$(
          PATH=${tested}/bin:$PATH
          fresh
          mkdir "$HOME/C#S"
          tmux new-session -d -s 1 -n a -c "$HOME/C##S" sleep 60 \; \
            set -g default-shell "$(command -v sh)" \; set -g automatic-rename off \; \
            new-window -d -t =1: -n b sleep 60 \; new-window -d -t =1: -n c sleep 60 \; \
            new-window -d -t =1: -n d sleep 60 \; new-session -d -s 2 -n e sleep 60 \; \
            new-window -d -t =2: -n f sleep 60 \; new-window -d -t =2: -n g sleep 60 \; \
            new-window -d -t =2: -n h sleep 60 \; \
            set-hook -g client-attached 'wait-for -S attached'
          ${pkgs.tmux}/bin/tmux -L outer -f /dev/null new-session -d 'env -u TMUX tmux attach -t =1'
          timeout 10 tmux wait-for attached
          client=$(tmux list-clients -F '#{client_name}')
          tmux send-keys -K -c "$client" M-t # after a: d to a new 2, e..h to 3
          tmux list-clients -F '#S:#I #{b:pane_start_path}'
          tmux select-window -t =1:4
          tmux send-keys -K -c "$client" M-t # after c, the last: on to a new 2
          tmux list-clients -F '#S:#I'
          tmux list-windows -a -F '#S:#I#W'
          ${pkgs.tmux}/bin/tmux -L outer kill-server
          tmux kill-server
        ) || true
        overflow=$(printf '%s\n' "$overflow" | tr '\n' ' ')
        if [ "$overflow" = "1:2 C#S 2:1 1:1a 1:2sh 1:3b 1:4c 2:1sh 3:1d 4:1e 4:2f 4:3g 4:4h " ]; then
          ok "M-t in a full session opens the window after the current one and pushes the session's last window into a new session next to it"
        else
          fail "M-t in full sessions left '$overflow', expected '1:2 C#S 2:1 1:1a 1:2sh 1:3b 1:4c 2:1sh 3:1d 4:1e 4:2f 4:3g 4:4h '"
        fi

        # Moving a window to another session (C-M-Enter, M-S-<n>) closes up
        # the window numbers of the session it left, as closing a window does:
        # tmux skips renumber-windows for a move-window given -s. M-S-<n> on a
        # window numbered past session <n>'s last window puts it right after
        # that window, where tmux would leave the numbers between empty, and
        # the client follows it there. With one session, C-M-Enter does
        # nothing, and shows nothing over the pane (send-keys -K prints what a
        # binding's run-shell would show there).
        moves=$(
          PATH=${tested}/bin:$PATH
          fresh
          tmux new-session -d -s 1 -n a sleep 60 \; new-window -d -t =1: -n b sleep 60 \; \
            new-window -d -t =1: -n c sleep 60 \; select-window -t =1:2 \; \
            set-hook -g client-attached 'wait-for -S attached'
          ${pkgs.tmux}/bin/tmux -L outer -f /dev/null new-session -d 'env -u TMUX tmux attach -t =1'
          timeout 10 tmux wait-for attached
          client=$(tmux list-clients -F '#{client_name}')
          tmux send-keys -K -c "$client" C-M-Enter 2>&1
          tmux new-session -d -s 2 -n d sleep 60 \; new-window -d -t =2: -n e sleep 60
          tmux send-keys -K -c "$client" C-M-Enter # b, to the end of 2
          tmux list-windows -a -F '#S:#I#W' | tr '\n' ' '
          tmux select-window -t =2:2
          tmux send-keys -K -c "$client" M-S-1 # e, to 1 as its window 2
          tmux list-windows -a -F '#S:#I#W' | tr '\n' ' '
          tmux new-session -d -s 3 -n f sleep 60
          tmux select-window -t =1:3
          tmux send-keys -K -c "$client" M-S-3 # c, window 3, to 3 as its window 2
          tmux list-windows -a -F '#S:#I#W' | tr '\n' ' '
          tmux list-clients -F '#S:#I'
          ${pkgs.tmux}/bin/tmux -L outer kill-server
          tmux kill-server
        ) || true
        if [ "$moves" = "1:1a 1:2c 2:1d 2:2e 2:3b 1:1a 1:2e 1:3c 2:1d 2:2b 1:1a 1:2e 2:1d 2:2b 3:1f 3:2c 3:2" ]; then
          ok "a window moved to another session leaves no gap in the numbers of the one it left, nor, numbered past the last window of the one it goes to, in that one's; with one session, C-M-Enter does nothing"
        else
          fail "C-M-Enter with one session, then on b of 1 (a b c), then M-S-1 on e of 2 (d e b), then M-S-3 on c of 1 (a e c) to 3 (f), left '$moves', expected '1:1a 1:2c 2:1d 2:2e 2:3b 1:1a 1:2e 1:3c 2:1d 2:2b 1:1a 1:2e 2:1d 2:2b 3:1f 3:2c 3:2'"
        fi

        # Ctrl+Alt+<n> (C-M-<n>) moves the current pane to window <n>, beside
        # that window's active pane, and the client follows it there. A pane
        # alone in its window takes the window along, and the windows after it
        # close up; in window <n> nothing moves; with no window <n>, the pane
        # moves to a new window after the last one, and a pane alone in its
        # window moves its window there, the windows closing up behind it. A
        # pane marked elsewhere, as a window drag marks one, stays where it is:
        # join-pane would take it. A stack's open pane leaves its stack, the
        # pane before it opening in its place, the one that left being the
        # last; a stack it leaves with one pane ends; and a stack's header moves
        # nowhere, held focused here with the hook that moves the focus off it
        # unset. The first key is typed as Alacritty sends it, CSI-u 3 with
        # Ctrl+Alt (7), into a client attached in a pane of a config-less tmux
        # server, as the drags above are; the others go through the client's
        # key table (send-keys -K). Each line is the session's windows, each
        # with its panes by their @n, H for a header, * on the active one, ^ on
        # a stack's member and m on the marked one, then + on the window the
        # client is on. Each step waits up to 5 s for its line: a stack's
        # header syncs on its own.
        panemoves=$(
          PATH=${tested}/bin:$PATH
          fresh
          tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 \; \
            split-window -h -t =1: \; new-window -d -t =1: \; new-window -d -t =1: \; \
            set-hook -g client-attached 'wait-for -S attached'
          for p in 1.1=a1 1.2=a2 2.1=b1 3.1=c1; do tmux set -p -t "=1:''${p%=*}" @n "''${p#*=}"; done
          ${pkgs.tmux}/bin/tmux -L outer -f /dev/null new-session -d 'env -u TMUX tmux attach -t =1'
          timeout 10 tmux wait-for attached
          client=$(tmux list-clients -F '#{client_name}')
          windows() {
            for w in $(tmux list-windows -t =1 -F '#{window_index}'); do
              printf '%s:%s%s\n' "$w" \
                "$(tmux list-panes -t "=1:$w" -F '#{?@stack_members,H,#{@n}}#{?pane_active,*,}#{?@stack_head,^,}#{?pane_marked,m,}' | paste -sd, -)" \
                "$(tmux display -p -t "=1:$w" '#{?window_active,+,}')"
            done | paste -sd' ' -
          }
          until_() {
            for _ in $(seq 50); do
              [ "$(windows)" = "$1" ] && break
              sleep 0.1
            done
            windows
          }
          key() { tmux send-keys -K -c "$client" "$1"; }
          ${pkgs.tmux}/bin/tmux -L outer send-keys -H $(printf '\033[51;7u' | od -An -tx1) # a2 to 3
          until_ '1:a1* 2:b1* 3:c1,a2*+'
          tmux select-window -t =1:2
          key C-M-1 # b1, alone in 2, to 1
          until_ '1:a1,b1*+ 2:c1,a2*'
          key C-M-1 # in 1
          until_ '1:a1,b1*+ 2:c1,a2*'
          key C-M-9 # b1 to a new window after the last
          until_ '1:a1* 2:c1,a2* 3:b1*+'
          tmux select-window -t =1:1
          key C-M-9 # a1, alone in 1, to after the last
          until_ '1:c1,a2* 2:b1* 3:a1*+'
          tmux select-window -t =1:1 \; select-pane -t =1:1.1 \; select-pane -m -t =1:2.1
          until_ '1:c1*,a2+ 2:b1*m 3:a1*'
          key C-M-3 # c1 to 3, b1 marked
          until_ '1:a2* 2:b1*m 3:a1,c1*+'
          tmux select-pane -M
          key M-h # c1 and d stacked, d open
          tmux set -p -t =1:3 @n d
          key M-h # e after d, open
          tmux set -p -t =1:3 @n e
          until_ '1:a2* 2:b1* 3:a1,H,e*^+'
          key C-M-1 # e to 1: d opens
          until_ '1:a2,e*+ 2:b1* 3:a1,H,d*^'
          tmux select-window -t =1:3
          key C-M-2 # d to 2: the stack ends
          until_ '1:a2,e* 2:b1,d*+ 3:a1,c1*'
          tmux select-window -t =1:3
          key M-h # c1 and f stacked, f open
          tmux set -p -t =1:3 @n f
          until_ '1:a2,e* 2:b1,d* 3:a1,H,f*^+'
          tmux set-hook -gu window-pane-changed \; \
            select-pane -t "$(tmux list-panes -t =1:3 -F '#{?@stack_members,#{pane_id},}' | grep .)"
          key C-M-1 # on the header
          until_ '1:a2,e* 2:b1,d* 3:a1,H*,f^+'
          ${pkgs.tmux}/bin/tmux -L outer kill-server
          tmux kill-server
        ) || true
        panemoves=$(printf '%s\n' "$panemoves" | tr '\n' ';')
        expected='1:a1* 2:b1* 3:c1,a2*+;1:a1,b1*+ 2:c1,a2*;1:a1,b1*+ 2:c1,a2*;1:a1* 2:c1,a2* 3:b1*+;1:c1,a2* 2:b1* 3:a1*+;1:c1*,a2+ 2:b1*m 3:a1*;1:a2* 2:b1*m 3:a1,c1*+;1:a2* 2:b1* 3:a1,H,e*^+;1:a2,e*+ 2:b1* 3:a1,H,d*^;1:a2,e* 2:b1,d*+ 3:a1,c1*;1:a2,e* 2:b1,d* 3:a1,H,f*^+;1:a2,e* 2:b1,d* 3:a1,H*,f^+;'
        if [ "$panemoves" = "$expected" ]; then
          ok "Ctrl+Alt+<n>, as Alacritty sends it, moves the current pane beside the active pane of window <n>, the client following it, a pane alone taking its window along and the windows closing up, nothing in window <n>, a new window after the last with no window <n>, never the marked pane, a stack's open pane leaving its stack, which opens the pane before it or ends with one pane, and never a stack's header"
        else
          fail "Ctrl+Alt+3 typed on a2 (a1|a2, b1, c1), then C-M-1 on b1, C-M-1 in 1, C-M-9 on b1, C-M-9 on a1, C-M-3 on c1 with b1 marked, M-h twice on c1, C-M-1 on the open e, C-M-2 on the open d, M-h on c1, and C-M-1 on the focused header left '$panemoves', expected '$expected'"
        fi

        # When a session closes, the numbered ones close up to 1..N, a session
        # 0 too (plain `tmux` names its first session 0): 0 1 3 becomes 1 2 3.
        renumber=$(
          PATH=${tested}/bin:$PATH
          fresh
          tmux new-session -d sleep 60 \; new-session -d -s 1 sleep 60 \; \
            new-session -d -s 2 sleep 60 \; new-session -d -s 3 sleep 60 \; kill-session -t =2
          for _ in $(seq 50); do
            [ "$(tmux list-sessions -F '#S' | tr '\n' ' ')" = "1 2 3 " ] && break
            sleep 0.1
          done
          tmux list-sessions -F '#S' | tr '\n' ' '
          tmux kill-server
        ) || true
        if [ "$renumber" = "1 2 3 " ]; then
          ok "sessions close up to 1..N when one closes, a session 0 included"
        else
          fail "sessions 0 1 2 3, after closing 2, are '$renumber', expected '1 2 3 '"
        fi

        # A new session takes the first of @colors that no other session
        # holds, and keeps it as the sessions renumber: closing 2 of 1 2 3
        # frees the second color for the next new session. A ninth session
        # gets none, until a closing session frees one, and M-r colors the
        # sessions with none or with one @colors lacks (M-r is pressed through
        # an attached client, as M-t is above). The bar's second line draws a
        # thin line under the window list, at full color under the current
        # window, the spaces at its ends included, and muted elsewhere
        # (@color_muted, which the breath test below checks against @colors),
        # in the color of the session the client is on, and in the bar's grey
        # for one with none; the first line draws that session's AI label, a
        # short sentence, three spaces after the session numbers (the labels
        # of 1 and 9 are set by hand; the others have none). In the client's
        # 100 columns, beside nine session numbers, 1's label fits left of the
        # centred list, spaces filling the room between the two; 9's
        # doesn't, and the list moves right to make room for it, but no more
        # than the client has: 9's is cut at a word and ends in …, until a
        # session closes, the room grows and it shows whole, the list still
        # moved. The room depends on the windows' names, so they are named a,
        # b and c: named
        # after their program, they are sleep on Linux but coreut on macOS,
        # which names a program after the file run (nixpkgs' sleep is a link
        # to coreutils). A color shows as its place in @colors, - for none or
        # for one not in @colors. The client draws UTF-8 (-u) and 24-bit color
        # (-T RGB), as Alacritty takes them.
        colors=$(
          PATH=${tested}/bin:$PATH
          fresh
          tmux new-session -d -s 1 -n a sleep 60 \; new-window -d -t =1: -n b sleep 60 \; \
            set -t =1: @label 'Docs review' \; set-hook -g client-attached 'wait-for -S attached'
          ${pkgs.tmux}/bin/tmux -L outer -f /dev/null new-session -d -x 100 -y 5 'env -u TMUX tmux -u -T RGB attach -t =1'
          timeout 10 tmux wait-for attached
          client=$(tmux list-clients -F '#{client_name}')
          palette=$(tmux show -gv @colors)
          held() {
            tmux list-sessions -F '#S #{@color}' | sort -n | awk -v p="$palette" '
              BEGIN { n = split(p, c, " "); for (i = 1; i <= n; i++) at[c[i]] = i }
              { printf "%s:%s ", $1, ($2 in at) ? at[$2] : "-" }'
            echo
          }
          # names <list>: wait up to 5 s for the sessions to be numbered <list>.
          names() {
            for _ in $(seq 50); do
              [ "$(tmux list-sessions -F '#S' | sort -n | tr '\n' ' ')" = "$1" ] && return
              sleep 0.1
            done
          }
          tmux new-session -d -s 2 sleep 60
          tmux new-session -d -s 3 sleep 60
          tmux kill-session -t =2
          names "1 2 "
          tmux new-session -d -s 3 sleep 60
          held
          for n in 4 5 6 7 8 9; do tmux new-session -d -s "$n" sleep 60; done
          tmux set -t =9: @label 'Reading CI logs of the nightly builds' \; rename-window -t =9: c
          held
          # The bar's two lines, as the client draws them: the colors the
          # second is drawn in at full color, the lighter and darker ones of
          # the glow (glow, which sweeps along the current window's part on a
          # switch, and glows from its middle now and then, its ends in
          # shadow) counted as the color they shade; then under when its line
          # runs
          # under the window list, the spaces between two windows included, and
          # nowhere else (the session numbers start the first line); then
          # thin when it is all ─; then lit and the number of the window over
          # its part at full color, when that part is under the current
          # window: under its text, which the first line draws in white, and
          # under the space at each end of it that the line runs under, so the
          # parts of two windows side by side meet; and the rest is in the
          # muted color of the client's session, none of it dimmed (SGR 2);
          # then centred when the window list is where it would be
          # centred alone, in the client's 100 columns, or else @ and the
          # column it starts at; then, when the session has a label, left
          # when it starts three spaces after the session numbers, or else +
          # and the spaces between them; then what the first line draws at
          # the list's left, the session's label, in brackets, followed by not
          # white unless all of it is white, as the current window's number
          # and name. Else the columns of each, with a - in each column, or
          # the line itself.
          line() {
            ${pkgs.tmux}/bin/tmux -L outer -u capture-pane -e -p -S 0 -E 1 | awk -v p="$palette" -v muted="$(tmux list-clients -F '#{E:@color_muted}')" -v glow="$(tmux list-clients -F '#{E:@color_glow0} #{E:@color_glow1} #{E:@color_glow2} #{E:@color_glow3} #{E:@color_glow4} #{E:@color_glow5} #{E:@color_glow6} #{E:@color_glow7} #{E:@color_glow8} #{E:@color_glow9} #{E:@color_glow10} #{E:@color_dim1} #{E:@color_dim2} #{E:@color_dim3} #{E:@color_dim4} #{E:@color_dim5} #{E:@color_dim6} #{E:@color_dim7} #{E:@color_dim8} #{E:@color_dim9}')" -v w=100 '
              BEGIN {
                n = split(p, c, " ")
                for (i = 1; i <= n; i++) at[c[i]] = i
                m = split(glow, g, " ")
                for (i = 2; i <= m; i++) lights[g[i]] = g[1]
              }
              # The columns of s: ch[i], the character (a ━ as =, a ─ as -,
              # a … as ~), fg[i], its 24-bit foreground, and dim[i], 1 when it
              # is dimmed, from the SGR codes before it.
              function cells(s, ch, fg, dim,    n, m, i, q, cur, d) {
                gsub(/━/, "=", s)
                gsub(/─/, "-", s)
                gsub(/…/, "~", s)
                while (s != "") {
                  if (match(s, /^\033\[[0-9;:]*m/)) {
                    m = split(substr(s, 3, RLENGTH - 3), q, ";")
                    for (i = 1; i <= m; i++) {
                      if (q[i] == "" || q[i] == 0) {
                        cur = ""
                        d = 0
                      } else if (q[i] == 39) cur = ""
                      else if (q[i] == 2) d = 1
                      else if (q[i] == 22) d = 0
                      else if (q[i] == 38 && q[i + 1] == 2) {
                        cur = sprintf("#%02x%02x%02x", q[i + 2], q[i + 3], q[i + 4])
                        i += 4
                      } else if (q[i] == 38 || q[i] == 48 || q[i] == 58) i += q[i + 1] == 2 ? 4 : 2
                    }
                    s = substr(s, RLENGTH + 1)
                    continue
                  }
                  ch[++n] = substr(s, 1, 1)
                  fg[n] = cur
                  dim[n] = d
                  s = substr(s, 2)
                }
                return n
              }
              # s with the gaps of 1 to max spaces between two -s filled in.
              function join(s, max) {
                while (match(s, "- {1," max "}-"))
                  s = substr(s, 1, RSTART) substr("--", 1, RLENGTH - 2) substr(s, RSTART + RLENGTH - 1)
                sub(/ +$/, "", s)
                return s
              }
              NR == 1 { n0 = cells($0, c0, f0, d0) }
              NR == 2 {
                n1 = cells($0, c1, f1, d1)
                thin = 1
                for (i = 1; i <= n0; i++) {
                  bar = bar (c0[i] == " " ? " " : "-")
                  white = white (c0[i] != " " && f0[i] == "#ffffff" ? "-" : " ")
                }
                bar = join(bar, 2)
                # The runs of the bar, from rs[i] to re[i]: the session
                # numbers, the current one white, then the number and label of
                # the session if it has a label, then the window list, the last.
                for (n = 0; match(substr(bar, (n ? re[n] : 0) + 1), /-+/); n++) {
                  rs[n + 1] = (n ? re[n] : 0) + RSTART
                  re[n + 1] = rs[n + 1] + RLENGTH - 1
                }
                for (i = rs[2]; n > 2 && i <= re[2]; i++) {
                  label = label c0[i]
                  if (c0[i] != " " && f0[i] != "#ffffff") nonwhite = 1
                }
                gsub(/~/, "…", label)
                lead = re[n - 1]
                bar = sprintf("%" lead "s", "") substr(bar, lead + 1)
                cur = join(sprintf("%" lead "s", "") substr(white, lead + 1), 1)
                # The window list: its text from column ws to we, and a space
                # at each end; centred alone, it starts at (w - width) / 2.
                ws = match(bar, /-+/)
                we = ws + RLENGTH - 1
                centred = ws - 2 == int((w - (we - ws + 3)) / 2)
                # The part of the line under the current window, from cs to
                # ce: under its text (cur), and under the space at each end of
                # it, but the space before the first window and after the
                # last, where the line stops (ws, we).
                cs = index(cur, "-")
                ce = length(cur)
                if (cs) {
                  if (cs > ws) cs--
                  if (ce < we) ce++
                }
                for (i = 1; cs && i <= ce; i++) part = part (i < cs ? " " : "-")
                for (i = 1; i <= n1; i++) {
                  under = under (c1[i] == " " ? " " : "-")
                  # lit at full color, blank in the muted one, ? dimmed.
                  mute = muted != "" && f1[i] == muted
                  lit = lit (c1[i] == " " ? " " : d1[i] ? "?" : mute ? " " : "-")
                  if (c1[i] != " " && c1[i] != "-") thin = 0
                  if (c1[i] != " " && !mute) {
                    f = (f1[i] in lights) ? lights[f1[i]] : f1[i]
                    k = (f in at) ? at[f] : "-"
                    if (index(seen, k) == 0) seen = seen k
                  }
                }
                sub(/ +$/, "", under)
                sub(/ +$/, "", lit)
                for (i = 1; i <= n1; i++) drawn = drawn c1[i]
                # The spaces between the session numbers and the label.
                gap = rs[2] - re[1] - 1
                print seen " " (under == bar ? "under" : bar "|" under) " " (thin ? "thin" : drawn) " " (lit == part ? "lit" c0[index(cur, "-")] : part "|" lit) " " (centred ? "centred" : "@" ws) (n > 2 ? (gap == 3 ? " left" : " +" gap) : "") " [" label (nonwhite ? " not white" : "") "]"
              }'
          }
          # drawn <want>: wait up to 5 s for the bar to be drawn as <want>.
          drawn() {
            for _ in $(seq 50); do
              [ "$(line)" = "$1" ] && break
              sleep 0.1
            done
            line
          }
          # on <session> <want>: switch the client there, and wait for <want>.
          on() {
            tmux switch-client -c "$client" -t "=$1"
            drawn "$2"
          }
          on 1 "1 under thin lit1 centred left [Docs review]"
          on 2 "3 under thin lit1 centred []"
          on 9 "- under thin lit1 @63 left [Reading CI logs of the nightly…]"
          # The part at full color follows the current window.
          tmux switch-client -c "$client" -t =1 \; select-window -t =1:2
          drawn "1 under thin lit2 centred left [Docs review]"
          # The client, on 9, stays on it as it is renumbered 8, and it takes
          # the color 4 frees.
          tmux switch-client -c "$client" -t =9
          tmux kill-session -t =4
          names "1 2 3 4 5 6 7 8 "
          held
          drawn "4 under thin lit1 @66 left [Reading CI logs of the nightly builds]"
          tmux set -u -t =2: @color \; set -t =3: @color '#000000'
          tmux send-keys -K -c "$client" M-r
          held
          ${pkgs.tmux}/bin/tmux -L outer kill-server
          tmux kill-server
        ) || true
        colors=$(printf '%s\n' "$colors" | tr '\n' '|')
        expected='1:1 2:3 3:2 |1:1 2:3 3:2 4:4 5:5 6:6 7:7 8:8 9:- |1 under thin lit1 centred left [Docs review]|3 under thin lit1 centred []|- under thin lit1 @63 left [Reading CI logs of the nightly…]|1 under thin lit2 centred left [Docs review]|1:1 2:3 3:2 4:5 5:6 6:7 7:8 8:4 |4 under thin lit1 @66 left [Reading CI logs of the nightly builds]|1:1 2:2 3:3 4:5 5:6 6:7 7:8 8:4 |'
        if [ "$colors" = "$expected" ]; then
          ok "each session gets a color of its own, kept as the sessions renumber, past eight once one frees, and on M-r if it has none; a thin line under the window list, muted but under the current window and the spaces at its ends, is drawn in the client's, and its AI label three spaces after the session numbers; the list stays where it is centred alone while the label fits at its left, and moves right, its line with it, as far as a longer label needs and the client has, past which the label is cut at a word"
        else
          fail "the colors of sessions 1 2 3 after closing 2 and opening 3, then of 9 sessions, the bar's second line on a client on 1, 2 and 9 and on 1's window 2, the colors after closing 4 and that line, and the colors after M-r with 2's unset and 3's not in @colors, are '$colors', expected '$expected'"
        fi

        # Next and previous session go in the bar's order, by number, not by
        # name as text (1 10 2 …): from 9, M-Tab, C-`, C-S-Enter, M-BTab,
        # C-Enter and C-S-` (Alacritty sends Ctrl+` / Ctrl+~ as CSI-u C-` /
        # C-S-`) go to 10 1 10 9 10 9. And a client whose session closes goes
        # to the one before it by number: closing 2 lands on 1, where
        # detach-on-destroy picks 10.
        cycle=$(
          PATH=${tested}/bin:$PATH
          fresh
          tmux new-session -d -s 1 sleep 60 \; set-hook -g client-attached 'wait-for -S attached'
          for n in 2 3 4 5 6 7 8 9 10; do tmux new-session -d -s "$n" sleep 60; done
          ${pkgs.tmux}/bin/tmux -L outer -f /dev/null new-session -d 'env -u TMUX tmux attach -t =9'
          timeout 10 tmux wait-for attached
          client=$(tmux list-clients -F '#{client_name}')
          for key in M-Tab 'C-`' C-S-Enter M-BTab C-Enter 'C-S-`'; do
            tmux send-keys -K -c "$client" "$key"
            tmux list-clients -F '#S'
          done
          tmux switch-client -c "$client" -t =2 \; kill-pane -t =2:
          for _ in $(seq 50); do
            [ "$(tmux list-clients -F '#S')" = 1 ] && break
            sleep 0.1
          done
          tmux list-clients -F '#S'
          ${pkgs.tmux}/bin/tmux -L outer kill-server
          tmux kill-server
        ) || true
        cycle=$(printf '%s\n' "$cycle" | tr '\n' ' ')
        if [ "$cycle" = "10 1 10 9 10 9 1 " ]; then
          ok "next and previous session go by number, from 9 to 10, and closing a session lands on the one before it by number"
        else
          fail "from 9 of 10 sessions, M-Tab C-\` C-S-Enter M-BTab C-Enter C-S-\`, then closing 2, left '$cycle', expected '10 1 10 9 10 9 1 '"
        fi

        # C-Enter in copy mode opens the link under the cursor instead, and the
        # pane stays in copy mode: a URL from any of its characters, the whole
        # of one that wrapped onto the next line (the pane is 30 columns wide,
        # the client's), without what prose puts around it, and an OSC 8 link,
        # which is how Claude marks its Markdown links, from its text. A cursor
        # on no link opens nothing, and word-separators, emptied for the read,
        # is as it was. C-Enter is pressed through an attached client, as M-t
        # is above. A stand-in xdg-open records what it is handed; it runs in
        # the background, so the records are sorted.
        links=$(
          mkdir "$HOME/bin"
          printf '%s\n' '#!${pkgs.bash}/bin/sh' 'printf "%s\n" "$1" >>"$HOME/opened"' >"$HOME/bin/xdg-open"
          chmod +x "$HOME/bin/xdg-open"
          PATH=$HOME/bin:${tested}/bin:$PATH
          fresh
          tmux start-server \; set -g default-shell "$(command -v sh)" \; \
            new-session -d -s 1 -x 30 -y 9 "printf '%s\n' 'no link here' 'go to https://a.example/p.' '(see <https://b.example/q>)' 'wiki https://c.example/a_(b)).' 'https://d.example/0123456789abcdef'; printf '\033]8;;https://e.example/z\033\\\\the docs\033]8;;\033\\\\\n'; sleep 60" \; \
            set-hook -g client-attached 'wait-for -S attached'
          ${pkgs.tmux}/bin/tmux -L outer -f /dev/null new-session -d -x 30 -y 10 'env -u TMUX tmux attach -t =1'
          timeout 10 tmux wait-for attached
          client=$(tmux list-clients -F '#{client_name}')
          for _ in $(seq 50); do
            case $(tmux capture-pane -p -t =1:) in *docs*) break ;; esac
            sleep 0.1
          done
          ws=$(tmux show -gv word-separators)
          tmux copy-mode -t =1:
          for text in link example/p https://b 'a_(b' cdef docs; do
            tmux send-keys -X -t =1: history-top \; send-keys -X -t =1: search-forward-text "$text"
            tmux send-keys -K -c "$client" C-Enter
          done
          for _ in $(seq 50); do
            [ "$(wc -l <"$HOME/opened")" -ge 5 ] && break
            sleep 0.1
          done 2>/dev/null
          sort "$HOME/opened"
          [ "$(tmux show -gv word-separators)" = "$ws" ] && echo separators
          tmux display -p -t =1: '#{pane_in_mode}'
          ${pkgs.tmux}/bin/tmux -L outer kill-server
          tmux kill-server
        ) || true
        links=$(printf '%s\n' "$links" | tr '\n' ' ')
        if [ "$links" = "https://a.example/p https://b.example/q https://c.example/a_(b) https://d.example/0123456789abcdef https://e.example/z separators 1 " ]; then
          ok "C-Enter in copy mode opens the link under the cursor, a wrapped URL or an OSC 8 link's text included, and stays in copy mode"
        else
          fail "C-Enter in copy mode on no link, then on the URLs a to d and the OSC 8 link e, left '$links', expected 'https://a.example/p https://b.example/q https://c.example/a_(b) https://d.example/0123456789abcdef https://e.example/z separators 1 '"
        fi

        # Alt+/ searches the text of every pane, scrollback included, in a
        # popup (tmux-boost search), and goes to the line picked. Its
        # rows, as the popup lists them, without the filler: the current
        # pane's lines first, newest first, each text once and no blank line;
        # then narrow's, whose window had the last output (it prints late a
        # second after the rest); then the others, which this sorts by
        # window. Each row is under its window as the bar names it, its
        # @wlabel or its name, a folded pane's under its stack's, and no
        # header is listed. narrow is 20 columns wide, so its first line takes
        # three screen rows, which come back as one line, the spaces at its
        # wrap kept. The preview of that line: as many blank lines as the
        # picker scrolls past to centre it, then its three rows highlighted,
        # then the lines after it. Then Alt+/, a query and Enter are typed
        # into an attached client, through the plain tmux hosting it: the
        # client lands on the line's pane, in copy mode, the line in the
        # middle of the screen where the history allows, the cursor and the
        # mark on it (jump-to-mark from the top finds it); in narrow, on the
        # line under the wrapped one, which moves up a row as the window takes
        # the client's 100 columns; and in the folded pane, which opens in its
        # stack first. Last, a jump to the other pane of a zoomed window.
        searched=$(
          PATH=${pkgs.fzf}/bin:${tested}/bin:$PATH
          fresh
          wrapped="start $(printf 'w%.0s' $(seq 30))     end"
          tmux start-server \; set -g default-command 'sleep 60' \; \
            new-session -d -s 1 -n one -x 30 -y 6 "echo alpha; echo; echo 'needle one'; echo alpha; sleep 60" \; \
            new-window -d -t =1: -n two "seq 300 | sed 's/^/filler /'; echo 'needle two'; seq 20 | sed 's/^/after /'; sleep 60" \; \
            set -w -t =1:two @wlabel 'Filler log' \; \
            new-window -d -t =1: -n st "echo 'folded text'; sleep 60" \; \
            new-session -d -s 2 -n narrow -x 20 -y 6 "echo '$wrapped'; echo 'needle three'; tmux wait-for go; echo late; sleep 60" \; \
            set-hook -g client-attached 'wait-for -S attached'
          tmux run-shell "tmux-boost stack below $(tmux display -p -t =1:st '#{pane_id}')"
          for _ in $(seq 50); do
            [ "$(tmux list-panes -s -t =stacks -F x 2>/dev/null | wc -l)" = 1 ] && break
            sleep 0.1
          done
          ${pkgs.tmux}/bin/tmux -L outer -f /dev/null new-session -d -x 100 -y 30 'env -u TMUX tmux attach -t =1:one'
          timeout 10 tmux wait-for attached
          client=$(tmux list-clients -F '#{client_name}')
          sleep 1.1
          tmux wait-for -S go
          for _ in $(seq 50); do
            case $(tmux capture-pane -p -t =2:) in *late*) break ;; esac
            sleep 0.1
          done

          tmux run-shell -t =1:one "tmux-boost search list >$HOME/rows"
          awk -F '\t' '$6 !~ /^(filler|after) / {
            gsub(/\033\[[0-9;]*m/, "", $5)
            sub(/ +$/, "", $5)
            print $5 "|" $2 "|" $3 "|" $4 "|" $6
          }' "$HOME/rows" >"$HOME/listed"
          head -n 5 "$HOME/listed"
          tail -n +6 "$HOME/listed" | sort -s -t '|' -k1,1

          FZF_PREVIEW_COLUMNS=30 tmux-boost search preview "$(tmux display -p -t =2: '#{pane_id}')" 0 3 >"$HOME/preview"
          {
            awk 'NF { exit } { n++ } END { print n }' "$HOME/preview"
            awk 'NF {
              lit = index($0, "\033[38;2;255;255;255;48;2;20;41;38m") == 1
              gsub(/\033\[[0-9;]*m/, "")
              sub(/ +$/, "")
              print (lit ? "*" : "") $0
            }' "$HOME/preview" | head -n 5
          } | paste -sd '|' -

          screen() { ${pkgs.tmux}/bin/tmux -L outer capture-pane -p; }
          search() {
            ${pkgs.tmux}/bin/tmux -L outer send-keys M-/
            for _ in $(seq 50); do
              screen | grep -qE '  [0-9]+/[0-9]+' && break
              sleep 0.1
            done
            ${pkgs.tmux}/bin/tmux -L outer send-keys -l "$1"
            for _ in $(seq 50); do
              screen | grep -qF "$1 1/" && break
              sleep 0.1
            done
            ${pkgs.tmux}/bin/tmux -L outer send-keys Enter
            for _ in $(seq 50); do
              [ "$(tmux display -p -c "$client" '#{pane_in_mode}')" = 1 ] && break
              sleep 0.1
            done
            read -r pane mode y height <<<"$(tmux display -p -c "$client" '#{pane_id} #{pane_in_mode} #{copy_cursor_y} #{pane_height}')"
            where=$(tmux display -p -c "$client" '#{session_name}:#{window_name}')
            line=$(tmux display -p -t "$pane" '#{copy_cursor_line}')
            if [ "$y" -eq $(((height - 1) / 2)) ]; then at=middle; else at=row$y; fi
            tmux send-keys -X -t "$pane" history-top \; send-keys -X -t "$pane" jump-to-mark
            printf '%s %s %s [%s] [%s]\n' "$where" "$mode" "$at" "$line" "$(tmux display -p -t "$pane" '#{copy_cursor_line}')"
            tmux send-keys -X -t "$pane" cancel
          }
          search 'needle two'
          search 'needle three'
          search 'folded text'
          # A jump to the other pane of a zoomed window keeps it zoomed.
          beside=$(tmux split-window -d -P -F '#{pane_id}' -t =1:one 'echo beside; sleep 60')
          tmux resize-pane -Z -t =1:one.1
          for _ in $(seq 50); do
            case $(tmux capture-pane -p -t "$beside") in *beside*) break ;; esac
            sleep 0.1
          done
          tmux-boost search jump "$beside" 0
          printf '%s %s\n' "$(tmux display -p -c "$client" '#{session_name}:#{window_name} #{pane_in_mode} #{?window_zoomed_flag,zoomed,unzoomed} [#{copy_cursor_line}]')" \
            "$([ "$(tmux display -p -c "$client" '#{pane_id}')" = "$beside" ] && echo on-it)"
          ${pkgs.tmux}/bin/tmux -L outer kill-server
          tmux kill-server
        ) || true
        expected="1:1 one|3|3|1|alpha
        1:1 one|2|2|1|needle one
        2:1 narrow|2|4|1|late
        2:1 narrow|1|3|1|needle three
        2:1 narrow|0|0|3|start $(printf 'w%.0s' $(seq 30))     end
        1:2 Filler log|300|300|1|needle two
        1:3 st|0|0|1|folded text
        100|*start wwwwwwwwwwwwww|*wwwwwwwwwwwwwwww|* end|needle three|late
        1:two 1 middle [needle two] [needle two]
        2:narrow 1 row1 [needle three] [needle three]
        1:st 1 row0 [folded text] [folded text]
        1:one 1 zoomed [beside] on-it"
        expected=$(printf '%s\n' "$expected" | sed 's/^ *//')
        if [ "$searched" = "$expected" ]; then
          ok "Alt+/ lists every pane's lines, the current pane's first, then by window activity, newest first, each once, a wrapped line whole, under the window as the bar names it, a folded pane's under its stack's and no header, previews a line highlighted where the picker centres it, and goes to the line picked in copy mode, centred, the cursor and the mark on it, in a window that rewraps as the client comes to it too, opens a folded pane in its stack first, and keeps a zoomed window zoomed, on the pane"
        else
          fail "Alt+/ over panes one, two (labelled Filler log), a folded st and a 20-column narrow left
        $searched
        expected
        $expected"
        fi

        # Closing a session's last window moves its clients to the previous
        # session, the one left of it in the status bar, instead of detaching.
        dod=$(fresh; ${tested}/bin/tmux start-server \; show -gv detach-on-destroy \; kill-server 2>/dev/null)
        if [ "$dod" = "previous" ]; then
          ok "closing a session's last window focuses the previous session"
        else
          fail "detach-on-destroy is '$dod', expected 'previous'"
        fi

        # Sessions render sorted by their number (not #{S:}'s creation order) so a
        # drag can reorder them; the sort is unrolled one filtered pass per number.
        sl=$(fresh; ${tested}/bin/tmux start-server \; show -gv status-left \; kill-server 2>/dev/null)
        case "$sl" in
          *"session_name},1}"*"session_name},2}"*"session_name},3}"*) ok "status-left renders sessions sorted by number" ;;
          *) fail "status-left is not the number-sorted unroll: '$sl'" ;;
        esac

        # A click on the bar goes by the click range under the pointer, not by
        # mouse_x, which counts from a pane. Every cell between
        # two names is in the range of one of them, so a click there picks the
        # nearer: a session label's range takes the space on either side of it
        # (none before the first), and a window's range one space at each end,
        # in place of window-status-separator, which tmux draws outside the
        # ranges. In the bar as tmux expands it, ( and ) below are where a
        # range starts and ends, and ranges that touch leave no cell between.
        ranges=$(
          PATH=${tested}/bin:$PATH
          fresh
          tmux new-session -d -s 1 -n a sleep 60 \; new-window -d -t =1: -n b sleep 60 \; \
            new-session -d -s 2 sleep 60 \; display -p -t =1: '#{E:status-format[0]}'
          tmux kill-server
        ) || true
        ranges=$(printf '%s\n' "$ranges" | sed -E -e 's/#\[[^]]*range=(session|window)[|][^]]*\]/(/g' -e 's/#\[norange[^]]*\]/)/g' -e 's/#\[[^]]*\]//g')
        slabel="$ranges $(binding root MouseDown1Status)"
        case "$slabel" in
          *"(1 )( 2 )"*"( 1 a )( 2 b )"*"session}\" { switch-client -t = ;"*) ok "a click on the bar, on a name or between two, picks the name under or nearest the pointer" ;;
          *) fail "bar click ranges / MouseDown1Status are '$slabel'" ;;
        esac

        # The current session's AI label (packages/tmux-session-name), a short
        # sentence, shows after the session numbers with no number before it,
        # spaces after it up to the centred list, cut to the room it has
        # (@wsession, which status-left ends in, drawn by @wsession_l and
        # padded to @PAD@; the color test above draws it there, whole and
        # cut), and each window's AI
        # name of one to three words in place of its program: switching
        # sessions or windows runs the labeller, and M-N pins a typed label or
        # asks the model again.
        label=$(fresh; ${tested}/bin/tmux start-server \; show -gv status-left \; show -gv @wsession_l \; show -gv window-status-current-format \; show -gv window-status-format \; show-hooks -g \; kill-server 2>/dev/null)$(binding root M-N)
        case "$label" in
          *"session_name},10}"*"#{E:@wsession}"*",9}},#{p/@PAD@/;s/"*":@label}}  ,}"*"#I #{?@wlabel,#{@wlabel},#W}"*"#I #{?@wlabel,#{@wlabel},#W}"*"client-session-changed[30] run-shell"*tmux-session-name*"session-window-changed[30] run-shell"*tmux-session-name*"@label_pin"*"tmux-session-name -force"*) ok "the bar shows the session's AI label, with no number before it, and the windows' AI names, refreshed on switches; M-N sets the label" ;;
          *) fail "status-left / @wsession label / window formats / label hooks / M-N are '$label'" ;;
        esac

        # Claude asks the terminal whether it shows images with a Kitty
        # graphics query, an APC string, which tmux takes for a title. The
        # query leaves the pane's title as it was: the title before it, which
        # a pane sets here by OSC 2 as claude does, in the same write as the
        # query or a second before it; or the host name, tmux's own, in a pane
        # that had none. A title right after the query stays, as does one that
        # starts with a G. Each pane prints done last, so that once done shows,
        # tmux has read all it wrote. The windows are made once the session is
        # up, as claude's are: a title tmux reads while it runs a hook's
        # commands, as it does making a session, runs no hook, and stays.
        kitty=$(
          PATH=${tested}/bin:$PATH
          fresh
          q="printf '\033_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\033\\\\'"
          title() { printf '%s' "printf '\033]2;$1\033\\\\'"; }
          tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n base 'sleep 60'
          tmux new-window -d -t =1: -n a "$(title Docs); $q; echo done; sleep 60"
          tmux new-window -d -t =1: -n b "$q; echo done; sleep 60"
          tmux new-window -d -t =1: -n c "$q; $(title Notes); echo done; sleep 60"
          tmux new-window -d -t =1: -n d "$(title Docs); sleep 1; $q; echo done; sleep 60"
          for w in a b c d; do
            for _ in $(seq 50); do
              tmux capture-pane -p -t "=1:$w" | grep -q done && break
              sleep 0.1
            done
          done
          tmux display -p -t =1:a '#{pane_title}' \; display -p -t =1:b '#{==:#{pane_title},#{host}}' \; \
            display -p -t =1:c '#{pane_title}' \; display -p -t =1:d '#{pane_title}' \; \
            select-pane -t =1:a -T 'Git status' \; display -p -t =1:a '#{pane_title}'
          tmux kill-server
        ) || true
        kitty=$(printf '%s\n' "$kitty" | tr '\n' ';')
        if [ "$kitty" = "Docs;1;Notes;Docs;Git status;" ]; then
          ok "a Kitty graphics query, which tmux takes for a title, leaves the pane's title as it was, or tmux's own; a title after it, or one starting with a G, stays"
        else
          fail "the titles of a pane that set Docs then sent a Kitty graphics query at once, of one that sent the query alone (1 for the host name), of one that sent it then set Notes, of one that set Docs then sent it a second on, then of the first once titled 'Git status', are '$kitty', expected 'Docs;1;Notes;Docs;Git status;'"
        fi

        # The titles that the query is put back to are kept in tmux's
        # environment, where setting them redraws no client: kept in an
        # option, each title redrew every attached client in full. A pane of
        # session 1 that sets ten titles, then sends a query that puts the
        # last back, sends nothing to a client on session 2, from once that
        # client has drawn: what tmux sent it stays put for 0.3 s. The glow
        # has no plan (@glow_plan, which tmux-boost writes, and this tmux
        # has none on its PATH), or its sweeps and pulses would redraw the
        # client's bar as the titles come.
        quiet=$(
          PATH=${tested}/bin:$PATH
          fresh
          q="printf '\033_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\033\\\\'"
          tmux start-server \; set -g default-shell "$(command -v sh)" \; set -g @glow_plan 0 \; new-session -d -s 1 -n base 'sleep 60' \; \
            new-session -d -s 2 'sleep 60' \; set-hook -g client-attached 'wait-for -S attached'
          tmux new-window -d -t =1: -n t "tmux wait-for go; for i in 1 2 3 4 5 6 7 8 9 10; do printf '\033]2;Title %s\033\\\\' \$i; sleep 0.05; done; $q; echo done; sleep 60"
          ${pkgs.tmux}/bin/tmux -L outer -f /dev/null new-session -d -x 50 -y 10 'env -u TMUX tmux attach -t =2'
          timeout 10 tmux wait-for attached
          sent=
          for _ in $(seq 30); do
            now=$(tmux list-clients -F '#{client_written}')
            [ "$now" = "$sent" ] && break
            sent=$now
            sleep 0.3
          done
          tmux wait-for -S go
          for _ in $(seq 50); do
            tmux capture-pane -p -t =1:t | grep -q done && break
            sleep 0.1
          done
          tmux display -p -t =1:t '#{pane_title}'
          echo $(($(tmux list-clients -F '#{client_written}') - sent))
          ${pkgs.tmux}/bin/tmux -L outer kill-server
          tmux kill-server
        ) || true
        quiet=$(printf '%s\n' "$quiet" | tr '\n' ';')
        if [ "$quiet" = "Title 10;0;" ]; then
          ok "a pane's titles, and a Kitty graphics query put back, send nothing to a client on another session: tmux keeps them where setting them redraws no client"
        else
          fail "a pane of session 1 that set ten titles then sent a Kitty graphics query has the title, then sent a client on session 2 the bytes, '$quiet', expected 'Title 10;0;'"
        fi

        # A pane that goes leaves its line in TITLE_WAS when tmux runs no
        # hook for it, as for one that kill-pane takes: the next pane made
        # drops it, and keeps those of the panes there are. -u: to a client
        # without UTF-8, as the build's is, tmux prints each newline as _.
        swept=$(
          PATH=${tested}/bin:$PATH
          fresh
          tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n base 'sleep 60'
          tmux new-window -d -t =1: -n a "printf '\033]2;Kept\033\\\\'; echo done; sleep 60" \; \
            split-window -d -t =1:a "printf '\033]2;Gone\033\\\\'; echo done; sleep 60"
          for p in 1 2; do
            for _ in $(seq 50); do
              tmux capture-pane -p -t "=1:a.$p" | grep -q done && break
              sleep 0.1
            done
          done
          lines() { tmux -u show-environment -gh TITLE_WAS | sed -n 's/^%[0-9]* //p' | sort | paste -sd, -; }
          tmux kill-pane -t =1:a.2
          lines
          tmux new-window -d -t =1: 'sleep 60'
          lines
          tmux kill-server
        ) || true
        swept=$(printf '%s\n' "$swept" | tr '\n' ';')
        if [ "$swept" = "Gone,Kept;Kept;" ]; then
          ok "the title kept for a pane that kill-pane takes, which runs no hook, goes once a new pane comes; a pane still there keeps its own"
        else
          fail "the titles kept for a pane titled Kept and one titled Gone, once kill-pane took the second, then once a new pane came, are '$swept', expected 'Gone,Kept;Kept;'"
        fi

        # A window whose Claude is working, its title "◐ <topic>" or
        # "◑ <topic>" (the two frames of its spinner) rather than
        # "✳ <topic>", gets a * after its name, and its session one after its
        # number, though the window isn't the session's current one; another
        # program's ◐ title doesn't count. Every * breathes, in frames that
        # only the status line draws (display expands them to nothing; the
        # next test watches them on a client), so this reads the marks
        # themselves, @claude_working after the window's name and
        # @claude_working_session. The stand-in claude
        # runs as the real one does on both systems: nixpkgs' claude runs the
        # file .claude-wrapped as claude, and tmux names a pane's program after
        # its argv[0] on Linux but after the file run on macOS. So it is a copy
        # of bash by that name, run as claude, which signals once it runs. -u:
        # the build has no UTF-8 locale, and tmux would print a non-ASCII mark
        # as _.
        working=$(
          PATH=${tested}/bin:$PATH
          fresh
          cp ${pkgs.bash}/bin/bash "$HOME/.claude-wrapped"
          tmux start-server \; set -g default-shell "$(command -v sh)" \; \
            new-session -d -s 1 -n a sleep 60 \; \
            new-window -d -t =1: -n b "exec -a claude $HOME/.claude-wrapped -c 'tmux wait-for -S up; sleep 60; :'" \; \
            new-session -d -s 2 sleep 60
          timeout 10 tmux wait-for up
          tmux -u select-pane -t =1:1 -T '◐ Docs'
          for title in '◐ Docs' '◑ Docs' '✳ Docs'; do
            tmux -u select-pane -t =1:2 -T "$title" \; \
              display -p -t =1:2 '#W#{E:@claude_working}|#{E:@claude_working_session}'
          done
          tmux -u display -p -t =1:1 '#W#{E:@claude_working}'
          tmux kill-server
        ) || true
        working=$(printf '%s\n' "$working" | tr '\n' ';')
        if [ "$working" = "b*|*;b*|*;b|;a;" ]; then
          ok "a window whose Claude is working gets a * after its name, and its session after its number"
        else
          fail "window 2 of session 1 with its mark, and its session's mark, with a claude working (◐, then ◑) then idle (✳), then window 1 with a ◐ title and its mark, are '$working', expected 'b*|*;b*|*;b|;a;'"
        fi

        # Every * breathes in its session's color, the current window's and
        # the client's own session's too. Working Claudes in session 1's
        # current window 1 and its window 2, and in session 2, on a client on
        # session 1 (as in the colors test above): the bar, sampled every
        # 100 ms for 3 s, longer than a breath, shows each * in one column,
        # in more than two colors, all frames of its session's color
        # (breathes; else the columns and colors it took). Then the frames
        # themselves, and the muted and glow colors of the line under the
        # window list (the colors test above, and tmux-glow): tmux.conf's are
        # the ones paletteColors makes from @colors; else the lines to put
        # there.
        breath=$(
          PATH=${tested}/bin:$PATH
          fresh
          cp ${pkgs.bash}/bin/bash "$HOME/.claude-wrapped"
          claude() { echo "exec -a claude $HOME/.claude-wrapped -c 'tmux wait-for -S $1; sleep 60; :'"; }
          tmux start-server \; set -g default-shell "$(command -v sh)" \; \
            new-session -d -s 1 -n a "$(claude a)" \; new-window -d -t =1: -n b "$(claude b)" \; \
            new-session -d -s 2 -n c "$(claude c)" \; set-hook -g client-attached 'wait-for -S attached'
          for up in a b c; do timeout 10 tmux wait-for "$up"; done
          tmux -u select-pane -t =1:1 -T '◐ a' \; select-pane -t =1:2 -T '◐ b' \; select-pane -t =2:1 -T '◑ c'
          ${pkgs.tmux}/bin/tmux -L outer -f /dev/null new-session -d -x 100 -y 5 'env -u TMUX tmux -u -T RGB attach -t =1'
          timeout 10 tmux wait-for attached
          { tmux show -t =1: -v @color; tmux show -t =2: -v @color; } | awk -f ${paletteColors} > "$HOME/frames"
          sleep 0.5
          # Each sample: the column and 24-bit foreground of each *, as
          # <column>:<color>, in the bar's order.
          for _ in $(seq 30); do
            ${pkgs.tmux}/bin/tmux -L outer -u capture-pane -e -p -S 0 -E 0 | awk '{
              s = $0; col = 0; fg = ""; out = ""
              while (s != "") {
                if (match(s, /^\033\[[0-9;:]*m/)) {
                  n = RLENGTH
                  q = substr(s, 3, n - 3)
                  if (match(q, /38;2;[0-9]+;[0-9]+;[0-9]+/)) {
                    split(substr(q, RSTART + 5, RLENGTH - 5), c, ";")
                    fg = sprintf("#%02x%02x%02x", c[1], c[2], c[3])
                  }
                  if (q == "" || q == "0" || q ~ /(^|;)39(;|$)/) fg = ""
                  s = substr(s, n + 1)
                  continue
                }
                col++
                if (substr(s, 1, 1) == "*") out = out " " col ":" fg
                s = substr(s, 2)
              }
              print substr(out, 2)
            }'
            sleep 0.1
          done | awk -v frames="$HOME/frames" '
            # The frames of session 1 (want 1) and session 2 (want 2): the
            # first two lines paletteColors printed.
            BEGIN {
              for (k = 1; k <= 2 && (getline l < frames) > 0; k++) {
                sub(/^set -g @breath[0-9]+ .#\{A:/, "", l)
                sub(/\}.$/, "", l)
                m = split(l, f, ",")
                for (i = 1; i <= m; i++) {
                  gsub(/^#\[fg=|\]\*$/, "", f[i])
                  frame[k, f[i]] = 1
                }
              }
              want[1] = 1; want[2] = 2; want[3] = 1; want[4] = 1
            }
            {
              if (NF > marks) marks = NF
              for (i = 1; i <= NF; i++) {
                split($i, a, ":")
                if (index(" " cols[i] " ", " " a[1] " ") == 0) cols[i] = cols[i] " " a[1]
                if (!((i, a[2]) in seen)) {
                  seen[i, a[2]] = 1
                  n[i]++
                  colors[i] = colors[i] " " a[2]
                  if (!((want[i], a[2]) in frame)) off[i] = 1
                }
              }
            }
            END {
              for (i = 1; i <= marks; i++) {
                if (cols[i] ~ /^ [0-9]+$/ && !off[i] && n[i] > 2) r = r " breathes"
                else r = r " [" substr(cols[i], 2) "|" substr(colors[i], 2) "]"
              }
              print substr(r, 2)
            }'
          { tmux show -gv @colors | tr ' ' '\n'; echo '#7a7c9e'; } | awk -f ${paletteColors} > "$HOME/frames"
          # Each line is set -g <name> '<value>': the value without its quotes.
          while read -r _ _ name value; do
            value=''${value#?}
            [ "$(tmux show -gv "$name")" = "''${value%?}" ] || { echo; cat "$HOME/frames"; break; }
          done < "$HOME/frames"
          ${pkgs.tmux}/bin/tmux -L outer kill-server
          tmux kill-server
        ) || true
        if [ "$breath" = "breathes breathes breathes breathes" ]; then
          ok "every * breathes in its session's color, the current window's and your session's too, and none moves"
        else
          fail "the marks of session 1 (yours), session 2, window 1 (current) and window 2, sampled for 3 s, then the lines tmux.conf makes from @colors (frames, muted and glow colors), are '$breath', expected 'breathes breathes breathes breathes' (when @colors or paletteColors changes, put the lines printed above in tmux.conf)"
        fi

        # The stand-in titles its pane as the packaged claude does; check that
        # it still does. Its title code declares the ◐/◑ spinner that
        # @claude_working matches and then the ✳ it shows once idle, as \u
        # escapes in the bundle, and the file is .claude-wrapped, the name tmux
        # sees on macOS. A failure means a claude-code update changed one of
        # them: see what claude writes now.
        if grep -aqE '\["\\u25D0","\\u25D1"],[[:alnum:]_$]+="\\u2733"' ${pkgs.claude-code}/bin/.claude-wrapped; then
          ok "the packaged claude, .claude-wrapped, still has the ◐/◑ title spinner the working mark matches, and the ✳ it shows once idle"
        else
          fail "${pkgs.claude-code}/bin/.claude-wrapped is missing, or no longer declares the title spinner \\u25D0/\\u25D1 followed by \\u2733: see what claude titles its pane now, and update @claude_working"
        fi

        # Programs inside tmux can neither set nor read the clipboard through it,
        # and messages still clear the status line they are drawn over (tmux 3.7+).
        opts=$(fresh; ${tested}/bin/tmux start-server \; show -sv set-clipboard \; show -sv get-clipboard \; show -gv message-style \; kill-server 2>/dev/null)
        case "$opts" in
          external*off*fill=terminal*) ok "panes can't set or read the clipboard; messages clear the status line" ;;
          *) fail "set-clipboard / get-clipboard / message-style are '$opts'" ;;
        esac

        # tmux can't detect that Alacritty takes synchronized updates; without
        # them, the cursor blinks on every move in fzf.
        features=$(fresh; ${tested}/bin/tmux start-server \; show -sv terminal-features \; kill-server 2>/dev/null)
        case "$features" in
          *alacritty:sync*) ok "tmux synchronizes its redraws in Alacritty" ;;
          *) fail "terminal-features lacks alacritty:sync: '$features'" ;;
        esac

        # Since tmux 3.8 a popup draws on a grey of its own; the pickers (Alt+/,
        # Alt+Enter, Alt+Shift+Enter) draw on the terminal's background, as the
        # panes do. Shown as a client draws it: a popup's blank cell, typed
        # nothing into, carries no background colour.
        popup=$(
          PATH=${tested}/bin:$PATH
          fresh
          tmux start-server \; set -g default-shell "$(command -v sh)" \; \
            new-session -d -s 1 sleep 60 \; set-hook -g client-attached 'wait-for -S attached'
          ${pkgs.tmux}/bin/tmux -L outer -f /dev/null new-session -d -x 40 -y 12 'env -u TMUX tmux attach -t =1'
          timeout 10 tmux wait-for attached
          tmux display-popup -c "$(tmux list-clients -F '#{client_name}')" -w 20 -h 6 'echo hello; sleep 60' &
          for _ in $(seq 50); do
            ${pkgs.tmux}/bin/tmux -L outer capture-pane -p | grep -q hello && break
            sleep 0.1
          done
          tmux show -gv popup-style
          # Row 6 is inside the popup, under hello. A background is 48;… or,
          # in 16 colours, 40-47 or 100-107 (49 puts the default back).
          ${pkgs.tmux}/bin/tmux -L outer capture-pane -e -p | sed -n 6p | grep -cE '\[(48;|4[0-7]m|10[0-7]m)' || true
          ${pkgs.tmux}/bin/tmux -L outer kill-server
          tmux kill-server
        ) || true
        popup=$(printf '%s\n' "$popup" | tr '\n' ' ')
        if [ "$popup" = "default 0 " ]; then
          ok "popups draw on the terminal's background, not tmux 3.8's grey"
        else
          fail "popup-style, then how many background colours a popup's middle row carries, are '$popup', expected 'default 0 '"
        fi
      '';
    };
  };
  # Each tests/<name>.sh runs only through its passthru.tests.<name> above:
  # shellcheck lints a file without one all the same.
  unrun = lib.subtractLists (lib.attrNames self.passthru.tests) (
    map (lib.removeSuffix ".sh") (lib.attrNames (builtins.readDir ./tests))
  );
in
assert lib.assertMsg (
  unrun == [ ]
) "wrappers/tmux: tests/<name>.sh needs a passthru.tests.<name>; without one: ${toString unrun}";
self
