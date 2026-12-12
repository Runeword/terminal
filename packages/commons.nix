# List of extra packages to include
{ pkgs }:

with pkgs;
[
  yazi # file manager
  ueberzugpp # images support for terminal
  gmailctl
  progress
  # qmk
  xdg-ninja
  pass
  httrack

  # _______________________________ CLI
  gh
  google-cloud-sdk
  firebase-tools
  jira-cli-go

  # _______________________________ AI
  antigravity-cli

  # _______________________________ Coreutils
  coreutils-full
  util-linux # provides the linux version of the column command, and flock, which tmux's stack.sh takes its lock with
  zoxide
  gomi
  fzf
  tree
  wget
  jq
  sshs

  # _______________________________ Monitoring
  htop
  btop
  procs
  gping
  hyperfine
  lsof

  # _______________________________ Development
  cowsay
  # atac
  ngrok
  awscli2
  sqlite
  # ast-grep
  watchexec # file watcher (powers the `gow` go dev loop)

  # _______________________________ Archivers
  ouch
  unzip

  # _______________________________ Git
  gitleaks # security scan
  # lazygit # tui
  onefetch # info
  lefthook # hooks
  git-absorb # auto git commit --fixup
  zsh-forgit # fuzzy git

  # _______________________________ Infra
  opentofu
  # lazydocker
  docker-compose
  # terraform

  # _______________________________ Files
  miller # cvs toolbox
  glow # markdown

  # Info
  fastfetch # System info

  # _______________________________ Nix
  # nix-prefetch-docker
  nix-search-tv # nixpkgs search for the np, npr and nps chords
  # nix-init
  # nix-update
  cachix
  direnv

  # _______________________________ Multimedia
  # asciinema # Terminal recorder
  # lux # Video downloader
  # qrcp # mobile QR files transfer

  # _______________________________ Disk
  ncdu # Disk usage tui
  erdtree # Disk usage cli
]
