{
  pkgs,
  files,
  permeance,
  zsh,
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
    # resolves in bundled mode, not just under $PERMEANCE_ROOT.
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
  # glow's (status-format[1]), picked the same way: @color_glow, the middle of
  # its band, the color taken half the way to white in OKLab (glow), its
  # lightness and its chroma alike, about as much lighter as the shimmer of
  # Claude's spinner is than its orange; and @color_glow_edge, either side of
  # it, a quarter of the way (edge). The smoke test checks tmux.conf's against
  # it.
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
    # The color c made by f: "muted", or "lifted" by t.
    function made(f, c, t) { return f == "muted" ? muted(c) : lifted(c, t) }
    # The format that picks a session's color made by f (made, above) by its
    # @color: the last color's, the grey's, for a session with none of the
    # others.
    function picker(f, t,    s, j) {
      s = made(f, c[NR], t)
      for (j = NR - 1; j >= 1; j--) s = sprintf("#{?#{==:#{@color},%s},%s,%s}", c[j], made(f, c[j], t), s)
      return s
    }
    BEGIN { pi = atan2(0, -1); n = 24; lo = 0.4; dim = 0.66; chroma = 0.5; glow = 0.5; edge = 0.25 }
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
      printf "set -g @color_glow '%s'\n", picker("lifted", glow)
      printf "set -g @color_glow_edge '%s'\n", picker("lifted", edge)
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
  # What the tools do outside tmux, a subcommand each (packages/tmux-tools),
  # the stack's steps and headers among them.
  tmuxTools = import ../../packages/tmux-tools { inherit pkgs; };
  # The pane search behind Alt+? (scripts/pane-search.sh), with its model and
  # the daemon its first query starts (packages/tmux-pane-search).
  tmuxPaneSearch = import ../../packages/tmux-pane-search { inherit pkgs; };
  # The programs tmux.conf and its scripts start by name, which the launcher
  # puts first on the PATH of the tmux it starts (pathPrefix), and so of its
  # server, every pane and every run-shell job, whatever terminal or shell
  # starts it: this tmux itself (out/bin), which the scripts and tmux-tools
  # call, and which has to be the server's own version; the tools' steps
  # (tmux-tools, and tmux-stack); the pane search (tmux-pane-search); the AI labeller, given; fzf, for
  # the pickers and the pane search; bash, for
  # the resurrect plugin; the GNU tools the scripts are tested with; and on
  # Linux xdg-open, to open a link (macOS's open is the system's). So tmux
  # runs the same in any terminal, kitty as Alacritty, rather than finding
  # them on the terminal's PATH.
  helpers =
    labeller:
    [
      "${permeance.out}/bin"
      tmuxTools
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
      description = "Each window key, typed into an attached client as Alacritty sends it, does what tmux.conf says: Ctrl+<n> goes to window <n> or back where the client came from, the next and previous window keys go round, the move keys carry the window one place or to window <n>, the client following it, Ctrl+Shift+<n> flashing it for its whole quarter of a second, the timer of a key pressed before it ending only that key's flash, M-t opens a window after the current one in the pane's directory, M-n opens a session between the client's and the next one, the sessions after it moving one number up, or after the last from a session without a number, M-w and M-W close a pane, a window or a session and go to the next or previous one, the numbers closing up, the session moves go round and close the session a window leaves empty, the picker takes the client to each window its cursor goes to, a click on the bar goes to the nearer window, and a window shows the labeller's name for it in place of its program's, which it shows cut to 6 characters while it has none";
      replacements = {
        tmux = tested;
        plainTmux = pkgs.tmux;
        inherit (pkgs) fzf;
        inherit tmuxSessionName tmuxTools;
      };
    };
    passthru.tests.pane-search = topic "pane-search" {
      description = "The pane search, with its model: the daemon its first query starts ranks the panes by the words of their titles and output, a word half typed and words they only mean included, and lands on the line that matched; Alt+?, typed into an attached client as Alacritty sends it, then the words and Enter, lands on the line of the pane they mean, in copy mode, and logs the pick; and the daemon ends with its tmux server";
      replacements = {
        tmux = tested;
        plainTmux = pkgs.tmux;
        inherit (pkgs) fzf;
        inherit tmuxPaneSearch tmuxTools;
      };
    };
    passthru.tests.sessions = topic "sessions" {
      description = "The formats the session keys run on, expanded without a client in each session of a case: the next and previous session by number, round from the last to the first, a session without a number left out, how many sessions have a number, the number after the last and whether it is free, the number M-n gives a new session, the one after the session's own, or after the last from a session without a number, and the commands that close a session, carry a window to the end of another or under its own number there, mark a session's last window for the session-closed hook, and open a session, the sessions from its number on moving one number up when one has it";
      replacements = {
        tmux = tested;
      };
    };
    passthru.tests.glow = topic "glow" {
      description = "The glow under the current window: lighter ─ between two half-lit ones run along the current window's part of the line under the window list, rightwards or, mirrored, leftwards, a few cells a step of 100 ms, the light as many cells wide, from where its first edge comes onto the part to where its last leaves it, over the ─ alone, then the line rests until the next sweep, under the first, a middle and the last window, a part of odd width included, in the bar's grey for a session with no color, as each step expands with the clock pinned and as an attached client draws it with the clock running, the other windows' parts left as they are; each sweep its own way, right or left, at a speed of its own, 2 to 4 cells a step, and starting 2.5 to 5.5 s after the one before it, all three varying all through the clock's 10 minutes; and the bar, drawn every 100 ms, measures the widths its label and pad are laid out from once a place it draws them";
      replacements = {
        tmux = tested;
        plainTmux = pkgs.tmux;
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
      description = "Verify tmux config loads without errors, uses the zsh wrapper, enables resurrect pane-content capture, turns passthrough off, copies through tmux-tools copy dedent, one paste buffer per copy without the indentation its lines share on screen, opens the link under the copy-mode cursor on Ctrl+Enter, searches the text of every pane, scrollback and folded panes included, on Alt+/ and goes to the line picked, in copy mode, centred and marked, opens the pane below on Alt+H, in three tmux calls, into a stack unless its column holds panes side by side, from a zoomed pane too, in one step that shows the new pane only where it stays, with its session's environment, in the directory of the pane it is pressed in, goes to the next and previous pane on Ctrl+Tab and Ctrl+Shift+Tab, through a stack's panes in tmux alone, waiting on no lock, as a click on a header's title and M-w/M-W in a stack do, and resizes no pane as it switches, nor takes a working Claude's mark off the bar for a redraw as it folds the Claude away, stacks a column's panes on Alt+Shift+Z, in two tmux calls, the focused one open under a list of the stack's titles, its own on the middle line, the last with two, the previous pane's right above it and the next pane's right under it, so that Ctrl+Tab goes down the list as down a column, each a plain line led by its pane's number in the stack, which a click opens, the border under the list in the focus colour and no empty row at the window's bottom, the folded panes waiting in a session of their own that the session keys leave out, the list drawn again, once, for every change to its stack and for none to another's, those that come while it draws included, each draw one tmux call, a header leaving no wait behind as it ends, and unstacks them again, in two calls too, a header that goes after its stack was taken apart leaving the window's panes as they are, the steps that change a stack taking turns on a lock that one which dies leaves to the others at once, the steps and headers running in Go (tmux-tools stack), takes none of zsh's default keys but those it means to, reorders windows by dragging their status-bar name, renders sessions sorted-by-number so they can be dragged to reorder too, picks the nearer name when a click on the bar falls between two, keeps M-t's window after the current one in a full session by pushing the session's last window into a new session next to it, moves a window to another session without leaving a gap in the window numbers of the one it left, moves the current pane to window <n> on Ctrl+Alt+<n> as Alacritty sends it, beside that window's active pane, the client following it, a stack's open pane leaving its stack, and with no window <n> to a new window after the last, closes the session numbers up to 1..N even from a session 0, gives each session a color of its own, which a thin line under the window list is drawn in, muted, greyer as well as darker, but under the current window and the spaces at its ends, where a glow runs along it in two lighter colors made from the session's, shows the current session's AI label three spaces after the session numbers, the window list staying centred as if alone, goes to the next and previous session by number and lands a client whose session closes on the one before it by number, shows each window's AI name of one to three words in place of its program, the names and the session's label made on session and window switches, the label also set with M-N, marks the windows and sessions whose Claude is working, each mark breathing in its session's color, the current window's and your session's too, puts a pane's title back when a Kitty graphics query takes its place, keeping titles where setting them redraws no client and dropping those of the panes that are gone as a new one comes, draws popups on the terminal's background, tells tmux that Alacritty and kitty take synchronized updates, and brings the programs its config starts on its own PATH, from a PATH that has none of them";
      script = ''
        # Each $(…) below runs its tmux server in a socket directory of its
        # own (fresh): kill-server returns before the server has exited, and a
        # server on its way out drops the clients that reach it, so a server
        # started on the same socket right after could lose its commands.
        fresh() { TMUX_TMPDIR=$(mktemp -d) && export TMUX_TMPDIR; }

        # The tmux under test brings what its config starts, tmux-tools among
        # it, on the PATH of every server it starts (helpers); a step run from
        # this shell, outside a server, finds it here, and the tests below
        # find flock, which holds the steps' lock in one of them.
        PATH=${pkgs.lib.getBin pkgs.util-linux}/bin:${tmuxTools}/bin:$PATH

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
          for c in tmux tmux-tools tmux-stack tmux-pane-search tmux-session-name fzf awk${pkgs.lib.optionalString pkgs.stdenv.hostPlatform.isLinux " xdg-open"}; do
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

        # Every copy goes through tmux-tools copy dedent. y, Y, Enter and a
        # mouse drag pass -CP, so the script's copy is the only paste buffer and
        # clipboard write, and the selection's corners; the copies left on
        # tmux's defaults reach it through copy-command.
        for key in y Y Enter MouseDragEnd1Pane; do
          copy=$(binding copy-mode-vi "$key")
          case "$copy" in
            *copy-pipe*-CP*"tmux-tools copy dedent"*selection_start_x*) ok "copy-mode-vi $key copies through tmux-tools copy dedent alone, with the selection's corners" ;;
            *) fail "copy-mode-vi $key is '$copy', expected a copy-pipe -CP through tmux-tools copy dedent with the selection's corners" ;;
          esac
        done
        cc=$(fresh; ${tested}/bin/tmux start-server \; show -sv copy-command \; kill-server 2>/dev/null)
        case "$cc" in
          *"tmux-tools copy dedent"*) ok "copy-command goes through tmux-tools copy dedent" ;;
          *) fail "copy-command is '$cc', expected tmux-tools copy dedent" ;;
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
            printf '%b' "''${c%%|*}" | tmux-tools copy dedent "''${c#*|}"
            tmux show-buffer
            printf '/'
          done
          tmux kill-server
        ) || true
        if [ "$dedents" = "$(printf 'a\n  b/a\n  b/a\n  b/a\n  b/a\n  b/bar baz\nnext/')" ]; then
          ok "tmux-tools copy dedent drops the indentation the copied lines share on screen and keeps the rest"
        else
          fail "tmux-tools copy dedent made '$dedents' of the six cases"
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
          PATH=${tested}/bin:$PATH
          fresh
          tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w \; \
            resize-window -t =1: -x 50 -y 16 \; set-hook -g client-attached 'wait-for -S attached'
          ${pkgs.tmux}/bin/tmux -L outer -f /dev/null new-session -d -x 50 -y 22 'env -u TMUX tmux -u -T RGB attach -t =1'
          timeout 10 tmux wait-for attached
          client=$(tmux list-clients -F '#{client_name}')
          ev() { ${pkgs.tmux}/bin/tmux -L outer send-keys -H $(printf '\033[<%s;%s;%s%s' "$@" | od -An -tx1); }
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
          drawn() {
            tmux -u capture-pane -e -p -t "$(header)" | awk '{
              w = index($0, "38;2;255;255;255") ? "*" : ""
              gsub(/\033\[[0-9;:]*m/, "")
              gsub(/─/, "-")
              print substr($0, 1, 12) w
            }' | paste -sd'|' -
          }
          # The client's first three lines under the bar's two.
          client() { ${pkgs.tmux}/bin/tmux -L outer -u capture-pane -p | sed -n '3,5p' | sed 's/─/-/g' | cut -c1-12 | paste -sd'|' -; }
          # The line under the header as the client draws it: how many ─, then
          # the colours they are drawn in.
          under() {
            row=$((3 + $(tmux display -p -t "$(header)" '#{pane_height}')))
            ${pkgs.tmux}/bin/tmux -L outer -u capture-pane -e -p | sed -n "$row"p | awk '{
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
          ${pkgs.tmux}/bin/tmux -L outer kill-server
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
          PATH=${tested}/bin:$PATH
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
          header() { tmux list-panes -t =1:w -F '#{?@stack_members,#{pane_id},}' | grep .; }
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
          PATH=${tested}/bin:$PATH
          fresh
          mkdir "$HOME/b dir" "$HOME/c dir"
          tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w -x 80 -y 30
          cur() { tmux display -p -t =1:w '#{pane_id}'; }
          below() { tmux-stack below "$(cur)" "$HOME/$1 dir" "printf '%s\n' \"\$PWD\" >\"\$HOME/ran-$1\"; exec sleep 60"; }
          who() { case $1 in "$a") echo a ;; "$b") echo b ;; "$c") echo c ;; *) echo "$1" ;; esac; }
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
          echo "''${panes# }|$(who "$(tmux show -pqv -t "$header" @stack_open)")"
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
          PATH=${tested}/bin:$PATH
          fresh
          mkdir "$HOME/start" "$HOME/one #S" "$HOME/two #S" "$HOME/three #S"
          tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w -c "$HOME/start" \; \
            set-hook -g client-attached 'wait-for -S attached'
          ${pkgs.tmux}/bin/tmux -L outer -f /dev/null new-session -d -x 50 -y 40 'env -u TMUX tmux attach -t =1'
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
          mh =1:w 'one #S'
          mh =1:w 'two #S'
          column=$(tmux new-window -t =1: -P -F '#{window_id}')
          tmux split-window -v -t "$column"
          mh "$column" 'three #S'
          ${pkgs.tmux}/bin/tmux -L outer kill-server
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
          PATH=${tested}/bin:$PATH
          fresh
          tmux start-server \; set -g default-shell "$(command -v sh)" \; \
            new-session -d -s 1 -n w -x 50 -y 30 \; split-window -h -t =1:w \; \
            split-window -v -t =1:w.1 \; select-pane -t =1:w.3 \; resize-pane -Z -t =1:w.3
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
          PATH=${tested}/bin:$PATH
          fresh
          tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w -x 50 -y 30
          tmux set-hook -ga window-layout-changed "if -F '#{==:#{session_name},1}' { run-shell \"echo '#{P/i:#{?@stack_members,H,#{?@stack_head,O,P}}#{pane_height}#{?pane_active,*,} }' >>$HOME/layouts\" }"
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
          PATH=${tested}/bin:$PATH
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
          PATH=${tested}/bin:$PATH
          fresh
          slow=$HOME/slow slowed=$HOME/slowed real=$(command -v tmux)
          mkdir "$HOME/shim"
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
          drawn() {
            tmux -u capture-pane -e -p -t "$(header)" | awk '{
              w = index($0, "38;2;255;255;255") ? "*" : ""
              gsub(/\033\[[0-9;:]*m/, "")
              gsub(/─/, "-")
              print substr($0, 1, 12) w
            }' | paste -sd'|' -
          }
          one=$(tmux display -p -t =1:w '#{pane_id}')
          tmux select-pane -t "$one" -T one \; run-shell "tmux-tools stack toggle $one '''"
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
          PATH=${tested}/bin:$PATH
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
            tmux run-shell "tmux-tools stack toggle $(tmux display -p -t "=1:$w" '#{pane_id}') '''"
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
          PATH=${tested}/bin:$PATH
          fresh
          mkdir "$HOME/steps"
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
            tmux run-shell "STEP=1 tmux-tools stack $1 $(tmux display -p -t "=1:$2" '#{pane_id}') '''"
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
          PATH=${tested}/bin:$PATH
          fresh
          tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w
          tmux run-shell "tmux-tools stack toggle $(tmux display -p -t =1:w '#{pane_id}') '''"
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
          PATH=${tested}/bin:$PATH
          fresh
          tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w
          toggle() { tmux run-shell "tmux-tools stack toggle $(tmux display -p -t =1:w '#{pane_id}') '''"; }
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
          PATH=${tested}/bin:$PATH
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
          PATH=${tested}/bin:$PATH
          fresh
          cp ${pkgs.bash}/bin/bash "$HOME/.claude-wrapped"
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
          mark() {
            h=$(tmux list-panes -t =1:w -F '#{?@stack_members,#{pane_id},}' | grep .)
            l=$(tmux -u capture-pane -e -p -t "$h" | grep Docs)
            case $l in
              *"Docs$esc[38;2;144;183;255m* "*) echo marked ;;
              *"Docs "*) echo plain ;;
              *) printf '%s\n' "$l" | sed "s/$esc/^[/g" ;;
            esac
          }
          claude=$(tmux display -p -t =1:w '#{pane_id}')
          tmux run-shell "tmux-tools stack toggle $claude '''"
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
          PATH=${tested}/bin:$PATH
          fresh
          cp ${pkgs.bash}/bin/bash "$HOME/.claude-wrapped"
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
          tmux run-shell "tmux-tools stack toggle $claude '''"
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
          PATH=${tested}/bin:$PATH
          fresh
          tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w \; \
            split-window -t =1:w \; set-hook -g client-attached 'wait-for -S attached'
          ${pkgs.tmux}/bin/tmux -L outer -f /dev/null new-session -d 'env -u TMUX tmux attach -t =1'
          timeout 10 tmux wait-for attached
          client=$(tmux list-clients -F '#{client_name}')
          tmux send-keys -K -c "$client" M-Z
          for _ in $(seq 50); do
            tmux has-session -t =stacks 2>/dev/null && break
            sleep 0.1
          done
          tmux send-keys -K -c "$client" C-M-Enter
          tmux list-windows -t =1 -F '#W' | paste -sd' ' -
          ${pkgs.tmux}/bin/tmux -L outer kill-server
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
          PATH=${tested}/bin:$PATH
          fresh
          tmux new-session -d -s 1 sleep 60 \; split-window -t =1: sleep 60 \; \
            split-window -t =1: sleep 60 \; new-window -d -t =1: sleep 60 \; \
            select-pane -t =1:1.1 \; set-hook -g client-attached 'wait-for -S attached'
          ${pkgs.tmux}/bin/tmux -L outer -f /dev/null new-session -d 'env -u TMUX tmux attach -t =1'
          timeout 10 tmux wait-for attached
          # press <bytes> <want>: type the bytes into the client, and wait up
          # to 5 s for it to be on <want>.
          press() {
            ${pkgs.tmux}/bin/tmux -L outer send-keys -H $(printf '%b' "$1" | od -An -tx1)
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
          ${pkgs.tmux}/bin/tmux -L outer kill-server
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
        # M-w closes x and opens x2, the next pane. Once the lock is let go,
        # that stack, left with one pane, ends: x2 stays in the window, beside
        # p and the second stack's header and open pane.
        through=$(
          PATH=${tested}/bin:$PATH
          fresh
          tmux start-server \; set -g default-shell "$(command -v sh)" \; new-session -d -s 1 -n w \; \
            resize-window -t =1: -x 90 -y 20 \; set-hook -g client-attached 'wait-for -S attached'
          ${pkgs.tmux}/bin/tmux -L outer -f /dev/null new-session -d -x 90 -y 26 'env -u TMUX tmux -u attach -t =1'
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
          ev() { ${pkgs.tmux}/bin/tmux -L outer send-keys -H $(printf '\033[<%s;%s;%s%s' "$@" | od -An -tx1); }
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
          kill "$holder"
          panes() { tmux list-panes -t =1:w -F '#{?@stack_members,H,#{pane_title}}' | paste -sd' ' -; }
          for _ in $(seq 50); do
            [ "$(panes)" = 'p x2 H y' ] && break
            sleep 0.1
          done
          panes
          ${pkgs.tmux}/bin/tmux -L outer kill-server
          tmux kill-server
        ) || true
        through=$(printf '%s\n' "$through" | tr '\n' ';')
        expected='x;x2;y;y2;p;y2;y; 1 x| 2 x2  2 y2| 1 y;x;x2;p x2 H y;'
        if [ "$through" = "$expected" ]; then
          ok "Ctrl+Tab and Ctrl+Shift+Tab go through a pane and two stacks, a click on a title opens its pane and M-w closes the open one, each at once with the steps' lock held; the headers redraw without it, and a stack left with one pane ends once it is let go"
        else
          fail "Ctrl+Tab five times, then Ctrl+Shift+Tab twice, from a pane beside two stacks with the steps' lock held, the headers' lines, a click on the first stack's first title, M-w, then the window's panes once the lock is let go, left '$through', expected '$expected'"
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
          PATH=${tested}/bin:$PATH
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
          PATH=${tested}/bin:$PATH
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
        # the stack at once; M-w opens d. The stack, left with one pane, then
        # ends: d stays in the window alone, and the stacks session goes.
        closed=$(
          PATH=${tested}/bin:$PATH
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
          panes() { tmux list-panes -t =1:w -F '#{?@stack_members,H,#{pane_title}}#{?@stack_head,+,}' | paste -sd' ' -; }
          for _ in $(seq 50); do
            [ "$(panes)" = d ] && break
            sleep 0.1
          done
          panes
          tmux list-sessions -F '#S' | paste -sd' ' -
          tmux kill-server
        ) || true
        closed=$(printf '%s\n' "$closed" | tr '\n' ';')
        if [ "$closed" = 'a;c;d;d;1;' ]; then
          ok "M-W and M-w in a stack open the pane before or after the open one, the other way from the first or the last, one right after the other, and a stack left with one pane ends"
        else
          fail "M-W from the second of four, then M-W, then M-w, each right after the other, the window's panes, then the sessions, left '$closed', expected 'a;c;d;d;1;'"
        fi

        # A pane's title in a stack (@stack_title_format, which the header
        # draws): the pane's own title, or its folder while the title is still
        # tmux's own, the host name; the program's name goes first unless it
        # is the shell, whose title is its prompt (.zshrc sets it). Two shells
        # and two other programs, each with a title and without. The program
        # is sleep, which macOS names after the file run, coreutils: its name
        # is read from tmux, and shown as <program>.
        titles=$(
          PATH=${tested}/bin:$PATH
          fresh
          mkdir "$HOME/proj"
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
          # second is drawn in at full color, the two lighter ones of the glow
          # (glow, which sweeps along the current window's part) counted as
          # the color they light; then under when its line runs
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
            ${pkgs.tmux}/bin/tmux -L outer -u capture-pane -e -p -S 0 -E 1 | awk -v p="$palette" -v muted="$(tmux list-clients -F '#{E:@color_muted}')" -v glow="$(tmux list-clients -F '#{E:@color_glow} #{E:@color_glow_edge} #{?@color,#{@color},#7a7c9e}')" -v w=100 '
              BEGIN {
                n = split(p, c, " ")
                for (i = 1; i <= n; i++) at[c[i]] = i
                split(glow, g, " ")
                lights[g[1]] = lights[g[2]] = g[3]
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
        # popup (tmux-tools search), and goes to the line picked. Its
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
          tmux run-shell "tmux-tools stack below $(tmux display -p -t =1:st '#{pane_id}')"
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

          tmux run-shell -t =1:one "tmux-tools search list >$HOME/rows"
          awk -F '\t' '$6 !~ /^(filler|after) / {
            gsub(/\033\[[0-9;]*m/, "", $5)
            sub(/ +$/, "", $5)
            print $5 "|" $2 "|" $3 "|" $4 "|" $6
          }' "$HOME/rows" >"$HOME/listed"
          head -n 5 "$HOME/listed"
          tail -n +6 "$HOME/listed" | sort -s -t '|' -k1,1

          FZF_PREVIEW_COLUMNS=30 tmux-tools search preview "$(tmux display -p -t =2: '#{pane_id}')" 0 3 >"$HOME/preview"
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
          tmux-tools search jump "$beside" 0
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
        # client has drawn: what tmux sent it stays put for 0.3 s. The glow's
        # clock is pinned (@glow_clock), or its sweeps would redraw the
        # client's bar as the titles come.
        quiet=$(
          PATH=${tested}/bin:$PATH
          fresh
          q="printf '\033_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\033\\\\'"
          tmux start-server \; set -g default-shell "$(command -v sh)" \; set -g @glow_clock 0 \; new-session -d -s 1 -n base 'sleep 60' \; \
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
