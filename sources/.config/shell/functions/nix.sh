#!/bin/sh

# Prompts the user to select one or more inputs from a specified Nix flake
# then updates the selected inputs.
# It exits the function if there is no inputs or no inputs are selected.
__update_flake_inputs() {
  local flake_path="$1"
  local flake_metadata
  flake_metadata=$(nix flake metadata "$flake_path" --json)

  local inputs
  inputs=$(echo "$flake_metadata" | jq --raw-output '.locks.nodes.root.inputs | keys[]')
  [ -z "$inputs" ] && return 1

  # The metadata and the jq filter reach the preview through fzf's environment,
  # never spliced into its command: a ' in the metadata (the flake's own
  # description, say) would end the quoting and run the rest as shell as soon
  # as the preview draws. fzf quotes the {} it substitutes.
  # The root's inputs map each input to its node, whose name can differ (input
  # nixpkgs is node nixpkgs_2 when the lock holds several nixpkgs). A follows
  # input maps to a path instead, with no node of its own: it keeps its name.
  # shellcheck disable=SC2016 # $n and $k are jq's; --arg binds $k in the preview
  local filter='.locks.nodes as $n | $n[($n.root.inputs[$k] | strings) // $k] | . + {"lastModified": (.locked.lastModified | if . then (. | strftime("%Y-%m-%d %H:%M:%S")) else null end)}'
  local selected_inputs
  # shellcheck disable=SC2016 # the preview's shell expands them
  selected_inputs=$(
    echo "$inputs" | FLAKE_METADATA="$flake_metadata" FLAKE_FILTER="$filter" fzf \
      --multi --info=inline:'' --reverse --no-separator --prompt='  ' --border none --cycle --height 70% --header-first --bind='ctrl-a:select-all' --header="nix flake update" \
      --preview 'printf "%s" "$FLAKE_METADATA" | jq --color-output --arg k {} "$FLAKE_FILTER"' \
      --preview-window right,75%,noborder
  )
  [ -z "$selected_inputs" ] && return 1

  for i in $(echo "$selected_inputs" | xargs); do
    # nix flake update "$i" "$flake_path"
    nix flake update --flake "$flake_path" "$i"
  done
}

# Allows the user to select a template from a specified Nix flake
# then adds the template to .envrc so direnv can load it.
# It exits the function if there is no templates or no template is selected.
__use_flake_template() {
  local flake_path="$1"

  local templates
  templates=$(nix flake show "$flake_path" --json | jq --raw-output '.templates | keys[]')
  [ -z "$templates" ] && return 1

  # --no-info --cycle \
  local selected_template
  selected_template=$(
    echo "$templates" | fzf \
      --multi --info=inline:'' --reverse --no-separator --prompt='  ' --border none --cycle --height 70% \
      --preview "bat --style=plain --color=always $(nix flake metadata "$flake_path" --json | jq -r .path)/{}/flake.nix" \
      --preview-window right,80%,noborder
  )
  [ -z "$selected_template" ] && return 1

  command mkdir -p nix
  (builtin cd nix && nix flake init --template "$flake_path"/#"$selected_template")

  grep -qxF "use flake ./nix" .envrc 2>/dev/null || printf 'use flake ./nix\n' >>.envrc
  # echo "use flake \"$flake_path/$selected_template\"" >>.envrc
  if ! grep "^\.direnv/$" .gitignore >/dev/null 2>&1; then
    echo ".direnv/" >>.gitignore
  fi

  direnv allow
}

# Shows the store paths of the flake in the current directory
__flake_references() {
  nix path-info . --json | jq
}

# Deletes the store paths of the flake in the current directory
__flake_references_delete() {
  # shellcheck disable=SC2046 # a store path holds no blank: one argument each
  nix store delete $(nix path-info . --json | jq -r '.[].path')
}

# Shows the store paths that refer to the flake in the current directory
__flake_referrers() {
  # shellcheck disable=SC2046 # a store path holds no blank: one argument each
  nix-store --query --referrers $(nix path-info . --json | jq -r '.[].path')
}

# Runs a flake at a commit picked in fzf (leader fc):
#   __flake_run_commit [FLAKE [ARG...]]
# lists FLAKE's commits, newest first, each previewed as its change, then nix
# runs FLAKE at the commit picked, handing ARG... to its app. FLAKE is what
# nix run takes, . by default, the repository you are in:
# - a path or a git+file: URL: the commits of what that repository has checked
#   out, or of the ref= its URL names, read from it, pushed or not. Its flake
#   is the nearest flake.nix up from the path, as nix run finds it.
# - a github:, gitlab: or sourcehut: URL, or a git+https:, git+http: or
#   git+ssh: one: the newest 500 commits of its default branch, or of the ref
#   it names, from a clone without file contents (the preview fetches what it
#   shows), made in the runtime dir and removed once one is picked.
# The URL's other parameters and its #fragment are kept. The chord hands it
# the typed line (#LINE): Space then fc picks among the commits of the
# repository you are in, and a flake typed first, then Alt+Space and fc, among
# that flake's. Quote a URL holding ? or #, which zsh would take for a glob.
# What runs is the flake's app at that commit, which can be another program
# than it is today.
__flake_run_commit() {
  local flake="${1:-.}" base frag="" query="" rest p kept="" ref="" host="" \
    kind="" owner="" name="" remote="" src="" top here sub="" repo tip=HEAD \
    tmp="" rev pinned
  [ "$#" -gt 0 ] && shift
  base=${flake%%'#'*}
  [ "$base" = "$flake" ] || frag=${flake#*'#'}
  case "$base" in
    *'?'*)
      query=${base#*'?'}
      base=${base%%'?'*}
      ;;
  esac
  # The URL's parameters but rev, which the commit picked replaces, and ref,
  # which names what to list.
  rest=$query
  while [ -n "$rest" ]; do
    p=${rest%%'&'*}
    if [ "$p" = "$rest" ]; then rest=""; else rest=${rest#*'&'}; fi
    case "$p" in
      rev=*) ;;
      ref=*) ref=${p#ref=} ;;
      host=*) host=${p#host=} kept="$kept&$p" ;;
      ?*) kept="$kept&$p" ;;
    esac
  done
  case "$base" in
    github:* | gitlab:* | sourcehut:*)
      kind=${base%%:*}
      owner=${base#*:}
      name=${owner#*/}
      owner=${owner%%/*}
      case "$name" in
        */*)
          ref=${name#*/}
          name=${name%%/*}
          ;;
      esac
      case "$kind" in
        github) remote=https://${host:-github.com}/$owner/$name ;;
        gitlab) remote=https://${host:-gitlab.com}/$owner/$name ;;
        sourcehut) remote=https://${host:-git.sr.ht}/$owner/$name ;;
      esac
      ;;
    git+https://* | git+http://* | git+ssh://*)
      kind=git
      remote=${base#git+}
      ;;
    git+file://*) src=${base#git+file://} ;;
    path:*) src=${base#path:} ;;
    /* | . | ./* | .. | ../*) src=$base ;;
    *)
      echo "flake: can't list the commits of $flake: give a path, a github:, gitlab: or sourcehut: URL, or a git+ one" >&2
      return 1
      ;;
  esac
  if [ -n "$src" ]; then
    top=$(git -C "$src" rev-parse --show-toplevel) || return 1
    here=$(builtin cd -- "$src" && pwd -P) || return 1
    while [ "$here" != "$top" ] && [ ! -e "$here/flake.nix" ] && [ -n "$here" ]; do
      here=${here%/*}
    done
    case "$here/" in "$top"/?*) sub=${here#"$top"/} ;; esac
    case "$top/$sub" in
      *[!A-Za-z0-9._/-]*)
        echo "flake: $top/$sub can't go in a flake URL as it is: it takes a path of letters, digits and ._/- only" >&2
        return 1
        ;;
    esac
    repo=$top
    tip=${ref:-HEAD}
  else
    tmp=$(mktemp -d "${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/flake-commits.XXXXXX") || return 1
    repo=$tmp/repo
    if ! GIT_TERMINAL_PROMPT=0 git clone --quiet --bare --filter=blob:none --depth=500 \
      ${ref:+"--branch=$ref"} -- "$remote" "$repo"; then
      command rm -rf -- "$tmp"
      return 1
    fi
  fi
  # --end-of-options: a ref that starts with - is no option of git log.
  # The repository reaches the preview through fzf's environment, never
  # spliced into its command, as in __update_flake_inputs.
  # shellcheck disable=SC2016 # the preview's shell expands it
  rev=$(git -C "$repo" log --format='%H%x09%h %ad %s' --date=short --end-of-options "$tip" -- |
    FLAKE_REPO=$repo fzf --reverse --no-separator --border none --cycle --height 70% \
      --info=inline:'' --header-first --prompt='  ' --header='enter: nix run' \
      --delimiter='\t' --with-nth=2.. --accept-nth=1 \
      --preview='git -C "$FLAKE_REPO" show --stat --patch --color=always {1}' \
      --preview-window='down,60%,border-top,wrap')
  [ -z "$tmp" ] || command rm -rf -- "$tmp"
  [ -n "$rev" ] || return 0
  case "$kind" in
    github | gitlab | sourcehut) pinned=$kind:$owner/$name/$rev ;;
    git) pinned=git+$remote kept="$kept${ref:+&ref=$ref}&rev=$rev" ;;
    *) pinned=git+file://$top kept="$kept${ref:+&ref=$ref}${sub:+&dir=$sub}&rev=$rev" ;;
  esac
  [ -z "$kept" ] || pinned="$pinned?${kept#&}"
  [ -z "$frag" ] || pinned="$pinned#$frag"
  printf "nix run '%s'\n" "$pinned" >&2
  if [ "$#" -gt 0 ]; then
    nix run "$pinned" -- "$@"
  else
    nix run "$pinned"
  fi
}

# Reloads the direnv environment. Under direnvrc's manual-reload mode, `direnv
# reload` only loads a flake's cached devshell again, so where nix-direnv has
# put its reload script on PATH (from .direnv/bin), that runs instead: it
# rebuilds the cache, then has direnv reload. Anywhere else, direnv reload.
__direnv_reload() {
  if command -v nix-direnv-reload >/dev/null 2>&1; then
    nix-direnv-reload
  else
    direnv reload
  fi
}

# Updates the local inputs (path: and git+file:) of the home-manager flake,
# then switches
__home_manager_switch() {
  local hm_path="${HOME_MANAGER_PATH:-$HOME/.config/home-manager}"
  local metadata
  metadata=$(nix flake metadata "$hm_path" --json)

  local local_inputs
  local_inputs=$(echo "$metadata" | jq -r '
    .locks.nodes as $nodes |
    $nodes.root.inputs // {} | keys[] |
    select($nodes[.].locked | .type == "path" or (.type == "git" and (.url | startswith("file:"))))
  ')

  if [ -n "$local_inputs" ]; then
    echo "$local_inputs" | while read -r input; do
      nix flake update --flake "$hm_path" "$input"
    done
  fi

  home-manager switch
}

# Interactively selects a package from Home Manager and return its full path
__home_manager_packages_list() {
  local selected package full_path

  selected=$(home-manager packages | fzf --info=inline:'' --reverse --no-separator --prompt='  ' --border none --header-first --header="home-manager packages") || return

  package=$(echo "$selected" | awk '{print $1}' | sed 's/-[0-9].*//')
  echo "Selected package: $package"

  if ! full_path=$(command -v "$package"); then
    echo "Command '$package' not found in PATH"
  elif ! full_path=$(readlink -f "$full_path"); then
    echo "Could not resolve full path for $package"
  else
    echo "Full path: $full_path"
  fi
}

# Interactively selects and switch to a home manager generation
__home_manager_generation_switch() {
  local selected_generation

  selected_generation=$(
    home-manager generations |
      fzf --info=inline:'' --reverse --no-separator --prompt='  ' --border none --cycle --height 70% --header-first --header="home-manager switch-generation" |
      awk '{print $NF}'
  )

  [ "$selected_generation" = "" ] && return 1

  "${selected_generation}/activate"
}

# Interactively selects and remove one or more home manager generations. The
# current one is left out of the list, as in __nixos_generation_remove:
# home-manager refuses to remove it.
__home_manager_generation_remove() {
  local generations hm_generations selected_generations
  generations=$(home-manager generations) || return 1
  hm_generations=$(echo "$generations" | grep -vF '(current)')

  if [ -z "$hm_generations" ]; then
    echo "Nothing to remove: the current generation is the only one"
    return 1
  fi

  selected_generations=$(
    echo "$hm_generations" |
      fzf --multi --info=inline:'' --reverse --no-separator --prompt='  ' --border none --cycle --height 70% --header-first --bind='ctrl-a:select-all' --header="home-manager remove-generations" |
      awk '{print $5}'
  )

  [ "$selected_generations" = "" ] && return 1

  echo "$selected_generations" | xargs home-manager remove-generations
}

# Deletes every home manager generation but the current one, then collects
# the garbage they leave
__home_manager_garbage_clean() {
  nix-env -p "${XDG_STATE_HOME:-$HOME/.local/state}/nix/profiles/home-manager" --delete-generations old &&
    nix-collect-garbage --verbose
}

# Interactively selects and switch to a nixos generation
__nixos_generation_switch() {
  local nixos_generations selected_generation
  nixos_generations=$(sudo nix-env --list-generations --profile /nix/var/nix/profiles/system | sort -rn)

  selected_generation=$(
    echo "$nixos_generations" |
      fzf --info=inline:'' --reverse --no-separator --prompt='  ' --border none --cycle --height 70% --header-first --header="nix-env --profile /nix/var/nix/profiles/system --switch-generation <generation>" |
      awk '{print $1}'
  )

  [ "$selected_generation" = "" ] && return 1

  echo "Switching to generation $selected_generation"
  sudo /nix/var/nix/profiles/system-"$selected_generation"-link/bin/switch-to-configuration switch
}

# Interactively selects and remove one or more nixos generations. The current
# one is left out of the list: nix-env refuses a list that names it and then
# removes none of the others, so select-all would remove nothing.
__nixos_generation_remove() {
  local generations nixos_generations selected_generations
  generations=$(sudo nix-env --list-generations --profile /nix/var/nix/profiles/system) || return 1
  nixos_generations=$(echo "$generations" | grep -vF '(current)' | sort -rn)

  if [ -z "$nixos_generations" ]; then
    echo "Nothing to remove: the current generation is the only one"
    return 1
  fi

  selected_generations=$(
    echo "$nixos_generations" |
      fzf --multi --info=inline:'' --reverse --no-separator --prompt='  ' --border none --cycle --height 70% --header-first --bind='ctrl-a:select-all' --header="nix-env -p /nix/var/nix/profiles/system --delete-generations <generations>" |
      awk '{print $1}'
  )

  [ "$selected_generations" = "" ] && return 1

  echo "$selected_generations" | xargs sudo nix-env -p /nix/var/nix/profiles/system --delete-generations

  sudo /run/current-system/bin/switch-to-configuration boot
}

# Deletes every home manager and NixOS generation but the current ones and
# collects the garbage they leave, hd and nd in one, then refreshes the boot
# menu, as ngr does, so it lists no deleted generation. The home manager
# profile goes first, as this user: root's nix-collect-garbage never sees it.
__nix_garbage_clean_all() {
  nix-env -p "${XDG_STATE_HOME:-$HOME/.local/state}/nix/profiles/home-manager" --delete-generations old &&
    sudo nix-collect-garbage --verbose --delete-old &&
    sudo /run/current-system/bin/switch-to-configuration boot
}

# Rebuilds the current system
__nix_system_rebuild() {
  if [ "$(uname)" = "Linux" ]; then
    sudo nixos-rebuild switch --flake "$HOME/nixos#$USER"
  elif [ "$(uname)" = "Darwin" ]; then
    sudo darwin-rebuild switch --flake "$HOME/.config/nix-darwin"
  fi
}

# Interactively search, run, or shell into a nix package
__nix_package() {
  local fzf_multi=""
  [ "$1" != "run" ] && fzf_multi="--multi"

  local selected
  selected=$(
    nix-search-tv print --indexes nixpkgs |
      fzf $fzf_multi --preview 'nix-search-tv preview --indexes nixpkgs {}' --scheme history --info=inline:'' --reverse --no-separator --prompt='  ' --border none --cycle --height 70% --header-first --preview-window right,60%,noborder --header="nix ${1:-search}"
  )
  [ -z "$selected" ] && return 1

  case "$1" in
    run)
      shift
      echo "nix run nixpkgs#${selected}${1:+ -- $*} "
      ;;
    shell) echo "nix shell $(echo "$selected" | sed 's/^/nixpkgs#/' | xargs) " ;;
    *) echo "$selected" | xargs ;;
  esac
}

# Interactively opens files from the nix store
__nix_store_open() {
  cd /nix/store && __open_file
}

# "dir": "contrib", "owner": "sourcegraph", "repo": "src-cli", "type": "github" type:owner/repo?dir=dir
# templates=$(nix flake metadata "$flake_path" --json | jq -r .path)
# --preview '[ -f {} ] && bat --style=plain --color=always {}' \
# nix-instantiate --parse templates/firebase/flake.nix | bat --language=nix
# cat templates/firebase/flake.nix | bat --language nix
# "nix flake update $HOME/flake"; # update all inputs
# github:Runeword/dotfiles?dir=flake/
# github:Runeword/dotfiles?dir=templates/$template
