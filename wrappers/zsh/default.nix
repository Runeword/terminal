{
  pkgs,
  files,
  permeance,
}:

let
  inherit (pkgs) lib;
  config = files.mkConfig "zsh-config" [
    ".config/zsh"
    ".config/shell"
    ".config/leader-aliases"
    ".config/readline"
    ".config/direnv"
  ];
  # Tools only the tests use. The leader-key picker (the
  # .config/zsh/plugins/leader-aliases plugin) renders the bundled
  # .config/leader-aliases/leader.conf through leader-aliases, and
  # leader-aliases-edit lines it up with it; Shift+Tab's search
  # (.config/shell/scripts/fm_rg.sh) matches through fm-query; gl's and
  # gda/gdc/gdd's rows (log-rows, path-rows) and gl's file tree come from
  # hunk-pick.
  leaderAliases = import ../../packages/leader-aliases { inherit pkgs; };
  fmQuery = import ../../packages/fm-query { inherit pkgs; };
  hunkPick = import ../../packages/git/hunk-pick { inherit pkgs; };
in
pkgs.symlinkJoin (finalAttrs: {
  name = "zsh-with-config";
  paths = [
    pkgs.zsh
    pkgs.zsh-autosuggestions
    config
  ];
  postBuild = ''
    ${permeance.installLauncher {
      binName = "zsh";
      compiled = true;
      configEnv = {
        ZDOTDIR = ".config/zsh";
        INPUTRC = ".config/readline/inputrc";
        DIRENV_CONFIG = ".config/direnv";
      };
      staticEnv = {
        NIX_OUT_SHELL = permeance.out;
      };
      flags = [ "--no-global-rcs" ];
    }}
  '';

  # One check per tests/<topic>.sh, a template: its row gives the topic's
  # description and, as replacements, the store paths its @…@ placeholders
  # stand for: exactly those, since replaceVars fails on a placeholder left
  # unfilled and on a path the file doesn't use. A check is named
  # zsh-<topic>, but for the smoke one, whose row names it after the wrapper.
  passthru.tests =
    let
      zsh = finalAttrs.finalPackage;
      topics = {
        smoke = {
          name = "zsh";
          description = "The wrapper execs the real zsh, and a login shell started through it is one";
          replacements = { inherit zsh; };
        };
        leader = {
          description = "The leader table renders, the picker reuses its rows and runs each kind of chord with bare redraws, on an empty or a typed line, ol writes the table back only valid and lined up, and Space and Enter keep their widgets in a bare zsh";
          replacements = { inherit zsh leaderAliases; };
        };
        gcloud = {
          description = "gc's secret › set reads its value silently and hands it to gcloud on stdin, and its project › set sets the project picked in fzf";
          replacements = { inherit zsh leaderAliases; };
        };
        utilities = {
          description = "yp prints and copies the current directory without a newline";
          replacements = { inherit zsh leaderAliases; };
        };
        nix = {
          description = "hgr and ngr list every generation but the current one, na deletes the old ones, collects the garbage and refreshes the boot menu, nh collects it with nh clean, un-rooting only the direnv shells and result links older than six months once its plan is confirmed, dr reloads direnv, hs refreshes the home-manager flake's local inputs, and fc runs a flake, the repository's or a URL's, at the commit picked";
          replacements = {
            inherit zsh leaderAliases;
            inherit (pkgs) jq git;
          };
        };
        zoxide = {
          description = "zr lists zoxide's directories after their scores, in score order while a query filters them, and removes the ones picked in fzf, and the jump list's preview shows no control character of a name";
          replacements = {
            inherit zsh leaderAliases;
            inherit (pkgs) fzf zoxide;
          };
        };
        go = {
          description = "god names Go dev builds after their go.mod module, and godc clears them";
          replacements = { inherit zsh; };
        };
        claude = {
          description = "Each claude chord hands nix run of the claude flake, by nix's full path, the profile, claude's arguments as typed and what this shell set (a credential, extra hosts, CLAUDE_SANDBOX=0, a live tree), in the very line the claude flake's claude-launcher check runs, the pickers add their plugins on top of the defaults or alone and run the flake's programs by store path, a window whose launch fails stays open, detached or not, while one it ran in closes, the start chord opens its launch in a pane stacked under the shell's through tmux-stack, or in a window when that opens none or the shell has none, the pane chord runs claude in the shell it was typed in, the openshell session chord runs claude-session with --pick, and the reviews, the openshell chords, the session tools and ca launch what was asked";
          replacements = {
            inherit zsh leaderAliases;
            inherit (pkgs) jq tmux;
          };
        };
        tmux = {
          description = "Outside tmux, the first session starts the tmux of this repo's flake, your checkout's main branch or else GitHub's, by Alt+T too, or the terminal's own when nix can't build it, while all else, and everything once a server runs, is the terminal's own, without nix, and a pane's tmux is its server's";
          replacements = {
            inherit zsh;
            inherit (pkgs) tmux;
          };
        };
        git = {
          description = "The git pickers lay out, search and open their rows, on real repos through the real fzf where it matters, gpn creates a private GitHub repo only where it can push to it, gcl clones the clipboard's URL with pbpaste as with wl-paste, and gg opens a repo's GitHub page only where GitHub has the repo";
          replacements = {
            inherit zsh leaderAliases hunkPick;
            inherit (pkgs) git fzf;
          };
        };
        fm = {
          description = "__open_file and __open_recent open what was picked, and Shift+Tab's search lists dotfiles but not .git, opens several picks as a quickfix list and, like __open_file, previews a file through fm-query";
          replacements = {
            inherit zsh fmQuery;
            inherit (pkgs) ripgrep;
          };
        };
        variables = {
          description = "Every fzf picker leaves f and y to its query, steps j/k by 1 or 5 rows with the search off and switches J/K with it, forgit's pickers open as the git pickers do, and EDITOR, VISUAL and MANPAGER fall back from nvim to vi and man's pager where nvim isn't installed";
          replacements = { inherit zsh; };
        };
        zshrc = {
          description = "The bundled .zshrc binds Shift+Space, Home/End, Shift+Tab, Tab and Alt+H, fires its empty-prompt shortcuts only at the prompt, puts the tools' completions on fpath, starts with a cache home inherited from elsewhere, creates GnuPG's home and pass's store private, and titles a tmux pane with its prompt, the folder and the git branch";
          replacements = {
            inherit zsh;
            inherit (pkgs) direnv;
          };
        };
      };
      onDisk = lib.mapAttrs' (file: _: lib.nameValuePair (lib.removeSuffix ".sh" file) null) (
        builtins.readDir ./tests
      );
      rows = lib.attrNames topics;
      bodies = lib.attrNames onDisk;
    in
    assert lib.assertMsg (rows == bodies)
      "wrappers/zsh: each tests/<topic>.sh needs a row in topics, and each row its file; without a row: ${toString (lib.subtractLists rows bodies)}; without a file: ${toString (lib.subtractLists bodies rows)}";
    lib.mapAttrs (
      topic:
      {
        name ? "zsh-${topic}",
        description,
        replacements,
      }:
      permeance.tests.mkSmoke {
        inherit name description;
        script = ". ${pkgs.replaceVars (./tests + "/${topic}.sh") replacements}";
      }
    ) topics
    // {
      shellcheck = pkgs.testers.shellcheck {
        name = "zsh-tests";
        src = ./tests;
      };
    };
})
