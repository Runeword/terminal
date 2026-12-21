{ pkgs }:

pkgs.buildGoModule {
  pname = "tmux-tools";
  version = "0.1.0";
  src = ./.;
  vendorHash = null;
  # tmux-stack, the name it had while it did only the stacks' steps, which
  # claude.bash runs: called so, it is tmux-tools stack.
  postInstall = ''
    ln -s tmux-tools $out/bin/tmux-stack
  '';
  meta.mainProgram = "tmux-tools";
}
