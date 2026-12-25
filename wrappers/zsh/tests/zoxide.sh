# shellcheck shell=bash disable=SC2016
# A template: Nix fills in each @…@ with a store path from this topic's row
# in ../default.nix before the check runs this file.
# SC2016 is off: the single-quoted code is for the zsh under test to expand.
#
# zr (zoxide.sh), and the jump list's preview (zoxide_preview.sh).

# leader-aliases separates a row's fields with a no-break space.
sep=$(printf '\302\240')

# zr lists zoxide's directories after their scores, keeps them in score
# order while a query filters them, and removes the ones picked in fzf,
# keeping the rest: a stand-in fzf records the rows it is offered and
# those the real one picks, by path, for a query that matches the first
# and the last of three, the last a path with a space that fzf's own
# ranking would put first.
zoxide_remove='. @zsh@/.config/shell/functions/zoxide.sh
  export _ZO_DATA_DIR=$HOME/zoxide
  mkdir -p "$_ZO_DATA_DIR" "$HOME/z/a" "$HOME/z/b" "$HOME/z/c d"
  zoxide add "$HOME/z/a" "$HOME/z/b" "$HOME/z/c d"
  zoxide add "$HOME/z/a" "$HOME/z/b"
  zoxide add "$HOME/z/a"
  fzf() { tee "$HOME/zr-offered" | @fzf@/bin/fzf --filter="a$ | d$" "$@" | tee "$HOME/zr-picked"; }
  __zoxide_remove && zoxide query --list'
if @leaderAliases@/bin/leader-aliases @zsh@/.config/leader-aliases/leader.conf |
  awk -F "$sep" '$1 ~ /^zr +$/ && $5 == "__zoxide_remove" && $6 == "run" { found = 1 } END { exit !found }' &&
  [ "$(PATH=@zoxide@/bin:$PATH @zsh@/bin/zsh -f -c "$zoxide_remove")" = "$HOME/z/b" ] &&
  [ "$(awk '{ print $1 }' "$HOME/zr-offered" | tr '\n' ' ')" = "12.0 8.0 4.0 " ] &&
  [ "$(awk -F / '{ print $NF }' "$HOME/zr-picked" | tr '\n' ,)" = "a,c d," ]; then
  ok "zr lists zoxide's directories after their scores, in score order while a query filters them, and removes the ones picked in fzf"
else
  fail "zr does not list the directories after their scores, or not in score order while a query filters them, or does not remove the ones picked in fzf, or removes others"
fi

# The jump list's preview lists a folder without the escape sequences its
# names hold (one that sets the terminal's title here), so none reaches fzf.
# The stand-in column leaves its columns as they are.
mkdir -p "$HOME/zp" "$HOME/stub" && : >"$HOME/zp/plain" && : >"$HOME/zp/$(printf 'x\033]0;title\007y')"
printf '#!/bin/sh\ncat\n' >"$HOME/stub/column" && chmod +x "$HOME/stub/column"
zp=$(PATH=$HOME/stub:$PATH sh @zsh@/.config/shell/scripts/zoxide_preview.sh "$HOME/zp")
case $zp in
  *"$(printf '\033]')"*) fail "the jump list's preview passes an escape sequence in a file's name to fzf" ;;
  *plain*'x?]0;title?y'*) ok "the jump list's preview lists a folder with ? for the control characters in its names" ;;
  *) fail "the jump list's preview does not list a folder's files: $zp" ;;
esac
