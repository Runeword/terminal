# tmux-boost (github:Runeword/tmux-boost), with tmux-stack beside it: the name
# claude.bash runs tmux-boost stack by, which the package itself leaves out.
{ pkgs, tmux-boost }:
pkgs.symlinkJoin {
  inherit (tmux-boost) name;
  paths = [ tmux-boost ];
  postBuild = "ln -s tmux-boost $out/bin/tmux-stack";
  meta.mainProgram = "tmux-boost";
}
