#!/bin/sh

# Prints its arguments as the words of a command, each quoted and after a
# space, so that whatever a name holds, a quote or a newline, stays in its word.
# The . keeps a name's last newlines, which $(...) drops.
__fm_words() {
  local word
  for word; do
    word=$(printf '%s.' "$word" | sed "s/'/'\\\\''/g")
    printf " '%s'" "${word%.}"
  done
}

__open_file() {
  # Select file(s) with fzf, if no selection do nothing
  local quoted item sd
  # The preview's temp files go in a dir of this session, removed when fzf
  # exits: fzf SIGKILLs a superseded preview, which can't clean up itself.
  sd=$(mktemp -d "${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/fm_open.XXXXXX") || sd=
  # In $HOME, fm_home.ignore skips its own big trees too; fd anchors its
  # patterns at the working directory, so it is added there only.
  set --
  [ "$PWD" = "$HOME" ] && set -- --ignore-file "$PERMEANCE_TREE/.config/shell/scripts/fm_home.ignore"
  # fzf separates its picks with NULs, as a name can hold a newline.
  # shellcheck disable=SC3045 # bash and zsh source this file; sh never runs it
  quoted=$(
    fd \
      -0 \
      --hidden \
      --strip-cwd-prefix \
      --no-ignore-vcs \
      --color never \
      "$@" |
      FM_SESSION_DIR=$sd fzf \
        --read0 \
        --print0 \
        --height 70% \
        --border none \
        --prompt='  ' \
        --multi \
        --keep-right \
        --reverse \
        --info=hidden \
        --no-separator \
        --cycle \
        --ansi \
        --header-first \
        --header=''\''exact !not [!]^prefix [!]suffix$' \
        --preview "$PERMEANCE_TREE/.config/shell/scripts/fm_preview.sh {}" \
        --preview-window right,55%,border-none,~2 \
        --bind='ctrl-a:select-all' \
        --bind='ctrl-o:execute(nohup setsid cursor ./{} > /dev/null 2>&1 &)' |
      while IFS= read -r -d '' item; do __fm_words "$item"; done
  )
  [ -n "$sd" ] && rm -rf -- "$sd"
  [ -n "$quoted" ] || return 1
  eval "set --$quoted"

  # If single directory selected, cd into it. History entries quote each name, so
  # recalling one reaches the same path, spaces and quotes included.
  if [ "$#" -eq 1 ] && [ -d "$1" ]; then
    cd "$1" || return 1
    [ "$BASH_VERSION" ] && history -s "cd$quoted"
    [ "$ZSH_VERSION" ] && print -rs -- "cd$quoted"
    return 0
  fi

  # Else open files in editor
  for item; do
    shift
    [ -f "$item" ] && set -- "$@" "$item"
  done
  [ "$#" -gt 0 ] || return 1

  # After --: fd's names are relative (--strip-cwd-prefix drops its ./), and nvim
  # runs a +cmd argument, so a file named "+so x.vim" would source x.vim. ctrl-o
  # hands cursor ./{} instead: it reads a leading tunnel as its subcommand too.
  printf '%s\0' "$@" | xargs -0 "$EDITOR" -- || return 1
  quoted=$(__fm_words "$@")
  [ "$BASH_VERSION" ] && history -s "$EDITOR --$quoted"
  [ "$ZSH_VERSION" ] && print -rs -- "$EDITOR --$quoted"
}

# find -L . \
#   \( -name '.git' \
#   -o -name 'flake-inputs' \
#   -o -name '.nix-defexpr' \
#   -o -name '.nix-profile' \
#   -o -path './.config/figma-linux/Cache' \
#   -o -path './.config/Slack/Cache' \
#   -o -path './.config/Slack/Service Worker' \
#   -o -path './.config/google-chrome' \
#   -o -path './.local/share/navi/cheats' \
#   -o -path './.local/share/containers/storage/overlay' \
#   -o -path './go/pkg' \
#   -o -name '.cache' \
#   -o -name '.tldrc' \
#   -o -name 'node_modules' \
#   -o -path './.local' \
#   -o -name '.direnv' \) \
#   -prune -o -printf '%P\n' 2>/dev/null |
#   tail -n +2 |

# Interactive ripgrep search (Shift+Tab on an empty command line). It prints the
# command that opens the picks, for the caller to run like a typed one: one pick
# is `nvim +LINE -- PATH`, several a quickfix list (`nvim -c 'call
# setqflist([...])' -c cfirst`). Esc prints nothing and returns fzf's status.
__ripgrep() {
  local sd selected ret qf file lnum
  # A dir per session holds the ctrl-g state and the preview's temp files (fzf
  # SIGKILLs a superseded preview, which can't clean up itself). A runtime dir
  # that is set but missing or unwritable gives way to TMPDIR.
  sd=$(mktemp -d "${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/fm_rg.XXXXXX" 2>/dev/null) ||
    sd=$(mktemp -d "${TMPDIR:-/tmp}/fm_rg.XXXXXX") || return 1
  # The binds and the preview read the scripts and that dir from the
  # environment, so no path is spliced into a command string. start:+ adds to
  # the global start binding (FZF_DEFAULT_OPTS unbinds the nav keys there).
  # focus and load step off the file header rows (field 4 = H): an upward move
  # keeps going up (Up on the first match still wraps), anything else down.
  # alt-i/i toggle only the nav keys: fzf's own filter stays off (--disabled).
  # Enter accepts only with a row to accept: fzf's own accept on an empty list
  # (no match, or none yet) would end the search and lose the query. The
  # preview takes the path as {s2}, which keeps a name's surrounding spaces.
  # shellcheck disable=SC2016
  selected=$(
    FM_SESSION_DIR=$sd fzf \
      --ansi \
      --disabled \
      --query "${*:-}" \
      --bind 'start:+transform-header("$PERMEANCE_TREE"/.config/shell/scripts/fm_rg_ignore.sh header "$FM_SESSION_DIR"/ignore)+reload("$PERMEANCE_TREE"/.config/shell/scripts/fm_rg.sh {q} "$FM_SESSION_DIR"/ignore)' \
      --bind 'change:reload:sleep 0.1; "$PERMEANCE_TREE"/.config/shell/scripts/fm_rg.sh {q} "$FM_SESSION_DIR"/ignore' \
      --bind 'ctrl-g:execute-silent("$PERMEANCE_TREE"/.config/shell/scripts/fm_rg_ignore.sh flip "$FM_SESSION_DIR"/ignore)+transform-header("$PERMEANCE_TREE"/.config/shell/scripts/fm_rg_ignore.sh header "$FM_SESSION_DIR"/ignore)+reload(sleep 0.1; "$PERMEANCE_TREE"/.config/shell/scripts/fm_rg.sh {q} "$FM_SESSION_DIR"/ignore)' \
      --multi \
      --delimiter '\t' \
      --with-nth 1 \
      --reverse \
      --border none \
      --prompt='  ' \
      --cycle \
      --info=inline-right \
      --height 70% \
      --no-separator \
      --header-first \
      --preview '"$PERMEANCE_TREE"/.config/shell/scripts/fm_preview.sh {s2} {3} {q}' \
      --preview-window 'right,55%,border-none,~2' \
      --bind 'focus:transform:[ {4} = H ] || exit 0; case {fzf:action} in up | up-match) echo up ;; page-up | half-page-up) [ "$FZF_POS" -gt 1 ] && echo up || echo down ;; *) echo down ;; esac' \
      --bind 'load:transform:[ {4} = H ] && echo down' \
      --bind 'ctrl-j:down,ctrl-k:up' \
      --bind 'alt-i:toggle-bind(j,k,g,G,i,q),i:toggle-bind(j,k,g,G,i,q)' \
      --bind 'ctrl-z:ignore' \
      --bind 'enter:transform:[ "$FZF_MATCH_COUNT" -gt 0 ] || [ "$FZF_SELECT_COUNT" -gt 0 ] && echo accept' \
      --bind 'esc:abort' \
      </dev/null
  )
  ret=$?
  rm -rf -- "$sd"
  [ "$ret" -eq 0 ] || return "$ret"

  # PATH<TAB>LINE per pick. A picked header stands for its file's first match,
  # unless a match of the same file is picked too.
  selected=$(printf '%s\n' "$selected" | awk -F '\t' '
    $4 == "M" { matched[$2] }
    $4 == "M" || $4 == "H" { n++; kind[n] = $4; path[n] = $2; line[n] = $3 }
    END {
      for (i = 1; i <= n; i++)
        if (kind[i] == "M" || !(path[i] in matched)) print path[i] "\t" line[i]
    }')
  [ -n "$selected" ] || return 1

  case $selected in
    *"
"*)
      # Several picks: a quickfix list, set from the picks as they are (nvim -q
      # reads a list back through 'errorformat', which misreads many lines and
      # names), with absolute paths, so the command opens the same places when
      # it is run again from history, anywhere. A path's \ and " are escaped
      # for Vim's string.
      qf=$(printf '%s\n' "$selected" | LC_ALL=C awk -F '\t' '
        {
          p = $1
          if (p !~ /^\// && ENVIRON["PWD"] !~ /[\001-\037\177]/) p = ENVIRON["PWD"] "/" p
          gsub(/[\\"]/, "\\\\&", p)
          qf = qf (NR > 1 ? ", " : "") "{\"filename\": \"" p "\", \"lnum\": " ($2 + 0) "}"
        }
        END { print "call setqflist([" qf "])" }')
      printf 'nvim -c %s -c cfirst\n' "$(printf '%s\n' "$qf" | LC_ALL=C sed "s/'/'\\\\''/g; s/.*/'&'/")"
      ;;
    *)
      file=${selected%%"	"*}
      lnum=${selected#*"	"}
      lnum=${lnum%%"	"*}
      [ -n "$lnum" ] && lnum="+$lnum "
      printf 'nvim %s-- %s\n' "$lnum" "$(printf '%s\n' "$file" | sed "s/'/'\\\\''/g; s/.*/'&'/")"
      ;;
  esac
}

__mkdir_cd() {
  mkdir --parents --verbose "$1" && cd "$1" || return 1
}

# __open_recent() {
# # Create a temporary file
# tempfile=$(mktemp)

# # Run nvim to write old files to the temporary file
# nvim -es -c 'redir! => myfiles | silent oldfiles | redir END | call writefile(split(myfiles, "\n"), "'$tempfile'")' -c 'q'

# # Use fzf to display the contents of the temporary file
# cat "$tempfile" | fzf

# # Clean up the temporary file
# rm "$tempfile"
# }

__open_recent() {
  tempfile=$(mktemp)
  trap 'rm -f "$tempfile"' EXIT

  # nvim -es reads no ShaDa unless -i names one: this is the viminfofile the
  # nvim config sets (~/neovim/config/lua/options.lua).
  nvim -es -i "${XDG_CACHE_HOME:-$HOME/.cache}/nvim/viminfo" "+redir! > $tempfile" '+oldfiles' '+redir END' '+qall'

  sed -n '/^[[:space:]]*[0-9]*:[[:space:]]*/s/^[[:space:]]*[0-9]*:[[:space:]]*//p' "$tempfile" |
    while IFS= read -r file; do
      # Skip man pages and non-existent files
      case "$file" in
        man:*) continue ;;
      esac
      [ -f "$file" ] && printf '%s\n' "$file"
    done |
    fzf \
      --reverse \
      --prompt='  ' \
      --no-separator \
      --info=inline:'' \
      --no-scrollbar \
      --height 70% \
      --header-first \
      --header='open recent' | {
    IFS= read -r selected_file
    [ "$selected_file" != "" ] && nvim "$selected_file"
  }
}

__open_editor_history() {
  local cmd
  cmd=$(
    fc -ln 1 |
      grep -E "^\s*$EDITOR .+" |
      awk '!seen[$0]++' |
      fzf --tac \
        --reverse \
        --prompt='  ' \
        --no-separator \
        --info=inline:'' \
        --no-scrollbar \
        --height 70%
  ) && sh -c "$cmd"
}

__rsync() {
  rsync \
    --archive \
    --verbose \
    --stats \
    --human-readable \
    --compress \
    --info=progress2 \
    --exclude 'node_modules' \
    "$@"
}

__ls() {
  ls --group-directories-first --format=horizontal
  printf "\n"
  printf '\033[3m\033[38;2;83;94;115m%s files, %s dirs\033[0m\n' "$(find . -maxdepth 1 -type f | wc -l)" "$(find . -mindepth 1 -maxdepth 1 -type d | wc -l)"
}

__cp() {
  # Get the last argument (destination)
  for dest in "$@"; do :; done

  # Create parent directory if it doesn't exist
  mkdir -p "$(dirname "$dest")"

  command cp --recursive --verbose "$@" 2>&1 | sed 's/ -> /\t->\t/' | column -t -s "$(printf '\t')"
}

# --color "hl:-1:underline,hl+:-1:underline:reverse" \
# --bind 'enter:become(vim {1} +{2})'
# "cd $(fd --type directory --hidden --follow --no-ignore --exclude .git --exclude node_modules | fzf --inline-info --cycle --preview 'ls -AxF {} | head -$FZF_PREVIEW_LINES' --preview-window right,50%,noborder --no-scrollbar)";
# "cd $(fd --type directory --hidden --follow --no-ignore | fzf --cycle)";
# "xdg-open $(fd --type file --hidden --follow --no-ignore --exclude .git --exclude node_modules | fzf)";
# --info=inline:'' \
