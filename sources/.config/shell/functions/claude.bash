#!/bin/bash
# shellcheck disable=SC2153

__CLAUDE_FZF="--reverse --no-separator --keep-right --border none --cycle --height 70% --info=inline:'' --header-first --prompt='  ' --wrap-sign='' --scheme=path"

# The claude flake, which the terminal doesn't build: what CLAUDE_FLAKE names,
# such as a commit (github:Runeword/claude/<rev>) or another checkout; else
# your checkout in ~/claude where there is one, as its main branch has it,
# which Nix reads again at each run, so that a commit there runs at once,
# pushed or not, and what is uncommitted doesn't; else GitHub's main branch,
# which Nix looks for a newer commit of at most once an hour, unless
# --refresh. A checkout at a path a flake URL can't take as it is (an absolute
# path of letters, digits and ._/- only) is passed over. A launch is `nix run`
# of it, and the pickers, ca and Alt+H (.zshrc) run its programs by store
# path, through __claude_flake_bin. openshell-nix's claude-sandbox picks its
# sandboxes' claude the same way. The checkout's branch is named in full,
# refs/heads/main: Nix resolves a short ref=main to a tag of that name first.
