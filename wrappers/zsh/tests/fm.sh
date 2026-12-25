# shellcheck shell=bash disable=SC2016
# A template: Nix fills in each @…@ with a store path from this topic's row
# in ../default.nix before the check runs this file.
# SC2016 is off: the single-quoted code is for the zsh under test to expand.
#
# fm.sh and its script: __open_file, __open_recent, and Shift+Tab's search
# (fm_rg.sh).

# __open_file hands the editor its picks after --: nvim runs a +cmd
# argument, so a file named "+so x.vim" would source x.vim.
mkdir -p "$HOME/pick" "$HOME/stub" && : >"$HOME/pick/+so x.vim"
printf '#!/bin/sh\nprintf "%%s\\n" "$@"\n' >"$HOME/stub/ed" && chmod +x "$HOME/stub/ed"
pick='. @zsh@/.config/shell/functions/fm.sh
  fd() { printf "+so x.vim\0"; }
  fzf() { cat; }
  __open_file'
if [ "$(cd "$HOME/pick" && EDITOR=$HOME/stub/ed @zsh@/bin/zsh -f -c "$pick")" = "$(printf -- '--\n+so x.vim')" ]; then
  ok "__open_file hands the editor its picks after --"
else
  fail "__open_file hands the editor its picks where an option goes"
fi

# A pick opens as itself whatever its name holds, a newline too: read a line
# at a time, "one<newline>two" would open the file two in its place. A folder
# among the picks is left out, and picked alone, changed into.
mkdir -p "$HOME/names/a folder" && : >"$HOME/names/two" && : >"$HOME/names/it's" && : >"$HOME/names/$(printf 'one\ntwo')"
printf '#!/bin/sh\nprintf "[%%s]" "$@"\n' >"$HOME/stub/words" && chmod +x "$HOME/stub/words"
picked='. @zsh@/.config/shell/functions/fm.sh
  fd() { printf "%s\0" "$PICKED"; [ -z "$PICKED2" ] || printf "%s\0" "$PICKED2" "a folder"; }
  fzf() { cat; }
  __open_file && print -rn -- "$PWD"'
picked_in() { (cd "$HOME/names" && PICKED=$1 PICKED2=$2 EDITOR=$HOME/stub/words @zsh@/bin/zsh -f -c "$picked"); }
if [ "$(picked_in "$(printf 'one\ntwo')" "it's")" = "[--][$(printf 'one\ntwo')][it's]$HOME/names" ] &&
  [ "$(picked_in 'a folder' '')" = "$HOME/names/a folder" ]; then
  ok "__open_file opens the files picked as their names have them, a newline or a quote in them too, and changes into a folder picked alone"
else
  fail "__open_file opens another file than the one picked for a name that holds a newline or a quote, or does not change into a folder picked alone"
fi

# __open_recent offers nvim's oldfiles newest first, read from the
# viminfofile the nvim config keeps under $XDG_CACHE_HOME: a stand-in
# nvim answers for that file only, a stand-in fzf picks the first line.
touch "$HOME/a" "$HOME/b"
recent='. @zsh@/.config/shell/functions/fm.sh
  nvim() {
    if [ "$1 $2 $3" = "-es -i $XDG_CACHE_HOME/nvim/viminfo" ]; then
      printf "1: %s\n2: %s\n" "$HOME/b" "$HOME/a" > "${4#+redir! > }"
    else
      printf "%s\n" "$*"
    fi
  }
  fzf() { head -n 1; }
  __open_recent'
if [ "$(XDG_CACHE_HOME=$HOME/cache @zsh@/bin/zsh -f -c "$recent")" = "$HOME/b" ]; then
  ok "__open_recent offers nvim's recent files newest first"
else
  fail "__open_recent does not offer nvim's recent files newest first"
fi

# Shift+Tab's search (fm_rg.sh) lists dotfiles too, as the rows fm.sh's
# binds read: a header per file, then each match; fields 2-4 are path,
# line, H|M. It skips .git, even with a plain rg like this one.
mkdir -p "$HOME/rg/.hidden" "$HOME/rg/.git" && printf 'x\nhello world\n' | tee "$HOME/rg/.git/config" >"$HOME/rg/.hidden/a.txt"
rgrows() { (cd "$1" && PATH=@ripgrep@/bin:@fmQuery@/bin:$PATH sh @zsh@/.config/shell/scripts/fm_rg.sh 'hel wor' | cut -f2-4); }
if [ "$(rgrows "$HOME/rg")" = "$(printf '.hidden/a.txt\t2\tH\n.hidden/a.txt\t2\tM')" ]; then
  ok "Shift+Tab's search lists a dotfile's match under its header, with its path and line, and skips .git"
else
  fail "Shift+Tab's search does not list a dotfile's match as header and match rows, or lists .git"
fi

# In $HOME it also skips $HOME's own big trees (fm_home.ignore), whose
# patterns rg anchors at its working directory: anywhere else they
# would hide a project's own go/pkg.
mkdir -p "$HOME/go/pkg" "$HOME/rg/go/pkg" && printf 'hello world\n' | tee "$HOME/go/pkg/c.txt" >"$HOME/rg/go/pkg/b.txt"
if rgrows "$HOME/rg" | cut -f1 | grep -qx go/pkg/b.txt && ! rgrows "$HOME" | cut -f1 | grep -qx go/pkg/c.txt; then
  ok "Shift+Tab's search skips \$HOME's own go/pkg in \$HOME only, not a project's"
else
  fail "Shift+Tab's search lists \$HOME's own go/pkg in \$HOME, or skips a project's"
fi

# The file picker and the search preview a file through fm-query, whose own
# tests cover what it shows: the stand-in fzf runs the preview it is handed as
# fzf does, its placeholders filled in, for a name with a quote and a space in
# it and, in the search, a match on line 2 of the term tw.
mkdir -p "$HOME/pv" && printf 'one\ntwo\n' >"$HOME/pv/it's a file"
previewed='. @zsh@/.config/shell/functions/fm.sh
  fd() { :; }
  fzf() {
    while [ "$1" != --preview ]; do shift; done
    sh -c "$(print -r -- "$2" | sed "s/{}/\"\$NAME\"/; s/{s2}/\"\$NAME\"/; s/{3}/2/; s/{q}/tw/")" >&2
    return 130
  }'
# What the function $1 previews, a reverse-videoed run between < and >.
preview_of() {
  (cd "$HOME/pv" && NAME="it's a file" FZF_PREVIEW_LINES=10 PATH=@fmQuery@/bin:$PATH @zsh@/bin/zsh -f -c "$previewed; $1" 2>&1 >/dev/null) |
    sed 's/\x1b\[38[0-9;]*m//g; s/\x1b\[0m//g; s/\x1b\[7m/</g; s/\x1b\[27m/>/g' | tr '\n' '|'
}
if [ "$(preview_of __open_file)" = "it's a file||    1 one|    2 two|" ] &&
  [ "$(preview_of '__ripgrep tw')" = "it's a file||    1 one|  <  2 <tw>o|" ]; then
  ok "the file picker and Shift+Tab's search preview a file through fm-query, the search's match and term marked"
else
  fail "the file picker or Shift+Tab's search does not preview a file through fm-query: $(preview_of __open_file) $(preview_of '__ripgrep tw')"
fi

# The search binds nothing to y either, so that y types into its query:
# a stand-in fzf says whether it was handed a binding for y.
rgy='. @zsh@/.config/shell/functions/fm.sh
  fzf() { case "$*" in *"--bind y:"* | *",y:"*) echo y >&2 ;; *) echo none >&2 ;; esac; return 130; }
  __ripgrep'
if [ "$(@zsh@/bin/zsh -f -c "$rgy" 2>&1)" = none ]; then
  ok "Shift+Tab's search binds nothing to y, which types into its query"
else
  fail "Shift+Tab's search binds y, which then does not type into its query"
fi

# Several picks open as a quickfix list set from them as they are (nvim
# -q would read them back through 'errorformat', which misreads many
# lines), with absolute paths; a picked header stands for its file's
# first match, another file's match picked or not. A runtime dir that
# is set but missing gives way to TMPDIR.
mkdir -p "$HOME/qf"
rgqf='. @zsh@/.config/shell/functions/fm.sh
  fzf() { printf "b.txt\tb.txt\t2\tH\n  3:x\tc.txt\t3\tM\n"; }
  __ripgrep'
if [ "$(cd "$HOME/qf" && XDG_RUNTIME_DIR=$HOME/missing @zsh@/bin/zsh -f -c "$rgqf")" = "nvim -c 'call setqflist([{\"filename\": \"$HOME/qf/b.txt\", \"lnum\": 2}, {\"filename\": \"$HOME/qf/c.txt\", \"lnum\": 3}])' -c cfirst" ]; then
  ok "Shift+Tab's search opens several picks, a header among them, as a quickfix list with absolute paths"
else
  fail "Shift+Tab's search does not open several picks as a quickfix list set from them, with absolute paths"
fi
