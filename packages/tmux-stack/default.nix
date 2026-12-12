{ pkgs }:

pkgs.buildGoModule {
  pname = "tmux-stack";
  version = "0.1.0";
  src = ./.;
  vendorHash = null;
}
