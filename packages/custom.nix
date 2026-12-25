{ pkgs, tmuxBoost }:

[
  (pkgs.buildGoModule {
    pname = "git-branches";
    version = "0.1.0";
    src = ./git/branches;
    vendorHash = "sha256-YWErl62Yel103dkol4M6ELFtZgm/iAxrGL/j+Fn63QY=";
    # TestStashApplyCmd runs the printed command in a real repo.
    nativeCheckInputs = [ pkgs.git ];
  })
  # fzf-query matcher of the interactive file search (fm_rg.sh), and the preview
  # beside it and the file picker. Here so it lands in packages.tools and is on
  # the interactive PATH inside the terminal, where fzf's reload/preview commands
  # invoke it.
  (import ./fm-query { inherit pkgs; })
  # Splits a git diff into selectable hunks and reassembles a chosen subset into
  # a valid patch. Backs the interactive hunk pickers behind the grd/gru leader
  # aliases (sources/.config/shell/functions/git.bash). Here so it lands in
  # packages.tools and is on the interactive PATH inside the terminal, where
  # those functions and their fzf preview invoke it by bare name.
  (import ./git/hunk-pick { inherit pkgs; })
  # Turns a picked subset of working-tree changes (a patch on stdin + untracked
  # files) into one real stash via temp-index plumbing, without touching the
  # index. Backs the hunk path of the gsp leader alias's two-level picker
  # (sources/.config/shell/functions/git.bash); on packages.tools PATH so
  # __git_pick_files invokes it by bare name.
  (import ./git/stash-hunks { inherit pkgs; })
  # Renders sources/.config/leader-aliases/leader.conf into the fzf rows
  # behind the leader-key picker (the sources/.config/zsh/plugins/leader-aliases
  # zsh plugin), and lines up its columns for leader-aliases-edit (-fmt). Here
  # so it lands in packages.tools and is on the interactive PATH inside the
  # terminal, where the zle widget and leader-aliases-edit invoke it by bare
  # name.
  (import ./leader-aliases { inherit pkgs; })
  # Labels a tmux session with what its windows are doing, asking a local
  # model (Qwen3.5 2B through llama.cpp, both pinned in its default.nix) from
  # each pane's program, folder, git branch and title; the status line shows
  # the current session's label after the session numbers
  # (sources/.config/tmux/tools/labels.conf, whose hooks and action run it, by bare
  # name). The tmux wrapper puts it on its server's PATH itself
  # (wrappers/tmux, helpers); here it is on the terminal's too, which hands it
  # to a tmux server started before the rebuild that brought it (tmux
  # set-environment -g PATH "$PATH"). Its model makes the closure 1.3 GB
  # larger.
  (import ./tmux-session-name { inherit pkgs; })
  # What the tmux tools (sources/.config/tmux/tools) do outside tmux, one
  # subcommand each (github:Runeword/tmux-boost): the steps of the stacked
  # panes (M-h, Alt+Shift+Z, a header's sync and release) and their headers,
  # the sessions' and windows' steps, the search through every pane's text,
  # and copy mode's copies and links; the stack's steps also as tmux-stack,
  # the name claude.bash runs.
  # The tmux wrapper puts it on its server's PATH itself (wrappers/tmux,
  # helpers); here it is on the terminal's too, for a tmux server started
  # before the rebuild that brought it, as above.
  tmuxBoost
  # The pane search behind Alt+?, which finds a pane from a few words by its
  # titles, folders and AI names and what it printed lately, by the words and
  # by what they mean (a 23 MB model and ONNX Runtime, pinned in its
  # default.nix). The tmux wrapper puts it on its server's PATH itself; here
  # it is on the terminal's too, as above.
  (import ./tmux-pane-search { inherit pkgs; })
]
