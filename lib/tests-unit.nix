# Pure-eval invariants for the terminal flake's wrappers.
#
# Each attribute is `{ expr = ...; expected = ...; }` and is consumed by
# `pkgs.lib.runTests`, surfaced as `checks.<system>.unit-tests`. Only
# attributes whose names start with `test` are picked up.
{
  lib,
  wrappers,
  terminal,
  devShellHelpers,
}:
let
  # The entries of sources/.claude/sandbox-pins, read the way claude-sandbox's
  # launcher reads them at every launch: `#` starts a comment, the blanks
  # around an entry and one trailing `/` go, and a line left empty is skipped.
  sandboxPins = lib.filter (entry: entry != "") (
    map (line: lib.removeSuffix "/" (lib.trim (lib.head (lib.splitString "#" line)))) (
      lib.splitString "\n" (builtins.readFile ../sources/.claude/sandbox-pins)
    )
  );
  # Whether a session finds the path read-only: it is listed, or sits under a
  # listed directory.
  pinned = path: lib.any (entry: path == entry || lib.hasPrefix "${entry}/" path) sandboxPins;
  # alacritty.toml's key bindings. A Nix string holds no NUL, which the link
  # hint's regex escapes as \u0000: that escape is read as \u0001.
  alacrittyBindings =
    (builtins.fromTOML (
      builtins.replaceStrings [ "\\u0000" ] [ "\\u0001" ] (
        builtins.readFile ../sources/.config/alacritty/alacritty.toml
      )
    )).keyboard.bindings;
  # Whether alacritty.toml binds the key of this name, with these modifiers, to
  # send these characters.
  alacrittySends =
    key: mods: chars:
    lib.any (
      binding:
      binding.key or null == key && binding.mods or null == mods && binding.chars or null == chars
    ) alacrittyBindings;
  esc = builtins.fromJSON ''"\u001b"'';
  # What the key table (wrappers/tmux/keys.nix) has the terminals send for the
  # key of these modifiers and this name: a sequence for each time the table
  # has the key.
  tableSends =
    mods: name:
    map (key: key.send) (
      lib.filter (key: key.mods == mods && key.name == name) (
        lib.concatMap (group: group.keys) wrappers.tmux.passthru.keys.groups
      )
    );
in
{
  testAllWrappersHaveSmoke = {
    expr = lib.all (w: w ? passthru.tests.smoke) (lib.attrValues wrappers);
    expected = true;
  };
  # alacritty is built via mkTerminal, not part of the wrappers attrset, so the
  # invariant above can't see it — assert its smoke test separately.
  testTerminalHasSmoke = {
    expr = terminal ? passthru.tests.smoke;
    expected = true;
  };
  # The keys tmux wants from a terminal are one table (wrappers/tmux/keys.nix),
  # which kitty takes as the include the tmux wrapper ships and Alacritty as
  # the block of alacritty.toml's bindings between its keys.nix markers: the
  # block has to be the table's, which keys-sync writes after an edit.
  testAlacrittyKeysFollowTmuxTable = {
    expr =
      let
        lines = lib.splitString "\n" (builtins.readFile ../sources/.config/alacritty/alacritty.toml);
        begin = lib.lists.findFirstIndex (l: lib.hasPrefix "  # keys.nix begin" l) null lines;
        end = lib.lists.findFirstIndex (l: l == "  # keys.nix end") null lines;
      in
      lib.concatStringsSep "\n" (lib.sublist (begin + 1) (end - begin - 1) lines);
    expected = wrappers.tmux.passthru.keys.alacritty;
  };
  # The `h` help print (devshells/default.nix) is generated from every owned
  # sub-shell's helper registry: no command is documented twice. That a helper
  # defined in another sub-shell is picked up at all, testTerminalHelpersLeaveDirenv
  # asserts below for terminal.nix's dev and bdl.
  testDevShellHelperNamesUnique = {
    expr =
      let
        names = map (helper: helper.name) devShellHelpers;
      in
      lib.length names == lib.length (lib.unique names);
    expected = true;
  };
  # `dev` rebuilds when its bakedSources change (devshells/terminal.nix). One
  # that no longer exists, e.g. after a move, would stop triggering rebuilds
  # silently. Lists the missing ones.
  testDevBakedSourcesExist = {
    expr = lib.filter (path: !builtins.pathExists (../. + "/${path}")) (
      lib.concatMap (helper: helper.bakedSources or [ ]) devShellHelpers
    );
    expected = [ ];
  };
  # dev, run and bdl open the window outside direnv's environment (devshells/
  # terminal.nix): one that inherits it loses the build's tools on its first cd
  # out of the repo. Lists the ones that are missing or don't.
  testTerminalHelpersLeaveDirenv = {
    expr =
      let
        leavesDirenv =
          name:
          lib.any (
            helper: helper.name == name && lib.hasInfix "/bin/direnv exec / " helper.text
          ) devShellHelpers;
      in
      lib.filter (name: !leavesDirenv name) [
        "dev"
        "run"
        "bdl"
      ];
    expected = [ ];
  };
  # A tmux server started in the window dev, run or bdl opens is the working
  # tree's, as the window is, and not main's: each names the tree in TMUX_FLAKE
  # (sources/.config/shell/functions/tmux.sh). Lists the ones that don't.
  testTerminalHelpersNameTheTreesTmux = {
    expr =
      let
        namesTree =
          name:
          lib.any (helper: helper.name == name && lib.hasInfix "TMUX_FLAKE=" helper.text) devShellHelpers;
      in
      lib.filter (name: !namesTree name) [
        "dev"
        "run"
        "bdl"
      ];
    expected = [ ];
  };
  # dev builds the terminal, then opens it; build only builds and run only
  # opens (devshells/terminal.nix).
  testBuildAndRunDoOneThingEach = {
    expr =
      let
        does =
          name: infix:
          lib.any (helper: helper.name == name && lib.hasInfix infix helper.text) devShellHelpers;
      in
      lib.genAttrs [ "dev" "build" "run" ] (name: {
        builds = does name "nix build";
        opens = does name "/bin/alacritty";
      });
    expected = {
      dev = {
        builds = true;
        opens = true;
      };
      build = {
        builds = true;
        opens = false;
      };
      run = {
        builds = false;
        opens = true;
      };
    };
  };
  # Alacritty sends Ctrl+Alt+<n> as CSI-u, the code point of <n> with modifier
  # 7 (Ctrl+Alt), which tmux reads as C-M-<n>, the keys that move the current
  # pane to window <n> (tmux.conf; the tmux smoke test types the sequence).
  # Nothing else reads alacritty.toml before a terminal opens, so this fails
  # too on a file that no longer parses. Lists the digits that send anything
  # else.
  testAlacrittySendsCtrlAltDigitsAsCsiU = {
    expr = lib.filter (
      digit: !alacrittySends "Key${toString digit}" "Control|Alt" "${esc}[${toString (48 + digit)};7u"
    ) (lib.range 0 9);
    expected = [ ];
  };
  # Alacritty sends Alt+Shift+<n> as CSI-u, the code point of <n> with
  # modifier 4 (Alt+Shift), which tmux reads as M-S-<n>, the keys that move
  # the current window to session <n> (tmux.conf; wrappers/tmux/tests/
  # windows.sh types the sequence), on Linux and on macOS alike. It reads the
  # press as the key Shift types (!) on Linux, but with Option on macOS as the
  # key alone (Key1), so the block binds both (wrappers/tmux/keys.nix). Lists
  # the digits that either one leaves out.
  testAlacrittySendsAltShiftDigitsOnLinuxAndMacos = {
    expr =
      let
        shifted = lib.stringToCharacters ")!@#$%^&*(";
      in
      lib.filter (
        digit:
        let
          csiU = "${esc}[${toString (48 + digit)};4u";
        in
        !(
          alacrittySends (lib.elemAt shifted digit) "Alt|Shift" csiU
          && alacrittySends "Key${toString digit}" "Alt|Shift" csiU
        )
      ) (lib.range 0 9);
    expected = [ ];
  };
  # Command+<n> goes to window <n>, as Ctrl+<n> does (macOS; Super
  # elsewhere): the key table has both terminals send it as they send
  # Ctrl+<n>, CSI-u, the code point of <n> with modifier 5 (Ctrl), which tmux
  # reads as C-<n> (tmux.conf; wrappers/tmux/tests/windows.sh types the
  # sequence). The Alacritty block follows the table (above), and tmux-kitty
  # checks that kitty runs the table's map over its own Command+<n>. Lists the
  # digits whose Command+<n> the table leaves out, has twice, or sends as
  # anything else.
  testCommandDigitsSendCtrlDigits = {
    expr = lib.filter (
      digit: tableSends [ "cmd" ] (toString digit) != [ "\\e[${toString (48 + digit)};5u" ]
    ) (lib.range 0 9);
    expected = [ ];
  };
  # Alt+<n> goes to session <n>, Alt+H opens the pane below, into a stack, and
  # Alt+Q detaches (tmux.conf's M-<n>, M-h and M-q): the key table has both
  # terminals send them as ESC before the key, which tmux reads as M-<key>, as
  # terminals on Linux send them already, and on macOS too, where Option types
  # a character (wrappers/tmux/tests/windows.sh types Alt+<n>, and ESC before
  # M-n's and M-w's letters). Lists the keys whose Alt+<key> the table leaves
  # out, has twice, or sends as anything else.
  testAltKeysSendEscKeys = {
    expr = lib.filter (name: tableSends [ "alt" ] name != [ "\\e${name}" ]) (
      map toString (lib.range 0 9)
      ++ [
        "h"
        "q"
      ]
    );
    expected = [ ];
  };
  # flake.nix spells out the ref of every input it fetches over ssh: a
  # claude-sandbox session's git shim refuses the ls-remote nix would use to
  # find the default branch, so updating one without a ref fails there, and
  # only there. Lists the ones that don't.
  testSshInputsNameTheirRef = {
    expr = lib.attrNames (
      lib.filterAttrs (
        _: node: lib.hasPrefix "ssh://" (node.original.url or "") && !(node.original ? ref)
      ) (lib.importJSON ../flake.lock).nodes
    );
    expected = [ ];
  };
  # The sandbox launcher pins what sources/.claude/sandbox-pins lists, and
  # refuses to launch on a list it can't use: a missing one, or an entry with an
  # empty, . or .. component or whitespace. A listed path that doesn't exist it
  # only reports, and leaves unpinned: a session could create it, and the host
  # would run what it finds there. Lists the entries that are malformed or
  # missing from sources/. How the launcher pins a list is claude-sandbox's own
  # test.
  testSandboxPinsExist = {
    expr = lib.filter (
      entry:
      lib.any (part: lib.hasInfix part "/${entry}/") [
        "//"
        "/./"
        "/../"
      ]
      || builtins.match ".*[[:space:]].*" entry != null
      || !builtins.pathExists (../sources + "/${entry}")
    ) sandboxPins;
    expected = [ ];
  };
  # What the host runs from this tree on its own stays pinned: the list's own
  # directory, the shell startup chain, the leader-key table, and the git,
  # delta and direnv config. Lists what no entry covers.
  testSandboxPinsCoverHostRunConfig = {
    expr = lib.filter (path: !pinned path) [
      ".claude"
      ".config/zsh"
      ".config/bash"
      ".config/shell/xdg.sh"
      ".config/shell/variables.sh"
      ".config/shell/aliases.sh"
      ".config/shell/functions"
      ".config/leader-aliases"
      ".config/git"
      ".config/delta"
      ".config/direnv"
    ];
    expected = [ ];
  };
  # What sessions are meant to edit stays writable, as the list's closing
  # comment says: the tmux config and the fzf scripts. Lists what an entry
  # covers anyway.
  testSandboxPinsLeaveEditableConfig = {
    expr = lib.filter pinned [
      ".config/tmux"
      ".config/shell/scripts"
    ];
    expected = [ ];
  };
}
