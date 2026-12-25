{ pkgs, tmuxBoost }:
import ./commons.nix { inherit pkgs; }
++ import ./custom.nix { inherit pkgs tmuxBoost; }
++ (
  if pkgs.stdenv.hostPlatform.isDarwin then
    import ./darwin.nix { inherit pkgs; }
  else
    import ./linux.nix { inherit pkgs; }
)
