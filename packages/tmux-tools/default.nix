{ pkgs }:

pkgs.buildGoModule {
  pname = "tmux-tools";
  version = "0.1.0";
  src = ./.;
  vendorHash = null;
  # tmux-stack, the name it had while it did only the stacks' steps, which
  # claude.bash runs: called so, it is tmux-tools stack. It is this build's
  # alone, for claude.bash: a release of the tools leaves it out, and
  # tmux-tools <tool> <step> is their only name.
  postInstall = ''
    ln -s tmux-tools $out/bin/tmux-stack
  '';
  meta.mainProgram = "tmux-tools";
}
