{ pkgs }:

[
  # Add macOS-specific packages here
  pkgs.fontconfig # Required for font configuration on macOS
  pkgs.gnupg # gpg for pass's keys: pass's own isn't on PATH, and macOS has none
]
