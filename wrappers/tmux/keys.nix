# The keys this tmux wants from the terminal it runs in, and what each sends:
# keys an ordinary terminal sends no distinct way, as CSI-u (Ctrl+Tab,
# Ctrl+<n>, Ctrl+Alt+<n>, Alt+Shift+<n>, Ctrl+Alt+Enter, …), which tmux reads
# whatever terminal sent them and passes on to the programs in its panes
# (extended-keys, tmux.conf), Command+<letter> as Alt+<letter>, Command+<n>
# as Ctrl+<n>, and Alt+<n>, Alt+H and Alt+Q as ESC before the key, also on
# macOS, where Option types a character. One table for every terminal:
# Alacritty's is the block of alacritty.toml's bindings between its keys.nix
# markers (keys-sync writes it; lib/tests-unit.nix checks it), kitty's the
# include the tmux wrapper ships, share/tmux/kitty.conf.
{ lib }:
let
  inherit (lib)
    concatMapStringsSep
    concatStringsSep
    elem
    filter
    optional
    replaceStrings
    stringToCharacters
    toInt
    toUpper
    ;

  # A key: its modifiers among cmd, ctrl, alt and shift, its name, unshifted
  # (a letter, a digit, grave, tab, enter, backspace, space or escape), and
  # what it sends, \e standing for ESC and \t for Tab.
  key = mods: name: send: { inherit mods name send; };
  letters = stringToCharacters "abcdefghijklmnopqrstuvwxyz";
  digits = [
    "1"
    "2"
    "3"
    "4"
    "5"
    "6"
    "7"
    "8"
    "9"
    "0"
  ];
  # A digit's codepoint, which its CSI-u names whatever the modifiers.
  code = digit: toString (48 + toInt digit);
  csiU =
    mods: modifier: digit:
    key mods digit "\\e[${code digit};${modifier}u";

  groups = [
    {
      note = "Command+<letter> as Alt+<letter>, and with Shift (macOS; Super elsewhere), but Command+C and Command+V, left to copy and paste.";
      keys =
        map (l: key [ "cmd" ] l "\\e${l}") (
          filter (
            l:
            !elem l [
              "c"
              "v"
            ]
          ) letters
        )
        ++ map (l: key [ "cmd" "shift" ] l "\\e${toUpper l}") letters;
    }
    {
      note = "Alt+H and Alt+Q as ESC before the letter: the pane below, into a stack, and detach. Terminals send them so on Linux already; on macOS, Option+H and Option+Q type ˙ and œ otherwise, and Command+H and Command+Q never reach Alacritty's bindings: its app menu takes them, to hide and to quit Alacritty.";
      keys = map (l: key [ "alt" ] l "\\e${l}") [
        "h"
        "q"
      ];
    }
    {
      note = "Ctrl+Shift+J, K and G as CSI-u.";
      keys = [
        (key [ "ctrl" "shift" ] "j" "\\e[106;6u")
        (key [ "ctrl" "shift" ] "k" "\\e[107;6u")
        (key [ "ctrl" "shift" ] "g" "\\e[71;6u")
      ];
    }
    {
      note = "Keys with no sequence of their own, as CSI-u, or xterm's for Ctrl+Backspace; Alt+Tab and Alt+Shift+Tab as ESC before the key.";
      keys = [
        (key [ "ctrl" ] "i" "\\e[105;5u")
        (key [ "shift" ] "enter" "\\e[13;2u")
        (key [ "ctrl" ] "enter" "\\e[13;5u")
        (key [ "ctrl" "shift" ] "enter" "\\e[13;6u")
        (key [ "alt" "shift" ] "enter" "\\e[13;4u")
        (key [ "shift" ] "backspace" "\\e[3;2~")
        (key [ "ctrl" ] "backspace" "\\e[27;5;127~")
        (key [ "shift" ] "space" "\\e[32;2u")
        (key [ "alt" ] "tab" "\\e\\t")
        (key [ "alt" "shift" ] "tab" "\\e\\e[Z")
        (key [ "shift" ] "tab" "\\e[Z")
        (key [ "ctrl" ] "tab" "\\e[9;5u")
        (key [ "ctrl" "shift" ] "tab" "\\e[9;6u")
        (key [ "ctrl" "alt" ] "tab" "\\e[9;7u")
        (key [ "ctrl" "alt" "shift" ] "tab" "\\e[9;8u")
        (key [ "ctrl" ] "escape" "\\e[27;5u")
        (key [ "shift" ] "escape" "\\e[27;2u")
      ];
    }
    {
      note = "Ctrl+` and Ctrl+Shift+` (~): the next and previous session; Ctrl+` sends NUL otherwise, as Ctrl+Space does.";
      keys = [
        (key [ "ctrl" ] "grave" "\\e[96;5u")
        (key [ "ctrl" "shift" ] "grave" "\\e[96;6u")
      ];
    }
    {
      note = "Ctrl+<n> and Ctrl+Shift+<n>: window <n>, and the current window moved to <n>.";
      keys = map (csiU [ "ctrl" ] "5") digits ++ map (csiU [ "ctrl" "shift" ] "6") digits;
    }
    {
      note = "Command+<n> as Ctrl+<n>, window <n> too (macOS; Super elsewhere), over the terminal's own Command+<n>, its tabs or windows, and Command+0, its font size reset.";
      keys = map (csiU [ "cmd" ] "5") digits;
    }
    {
      note = "Alt+<n> as ESC <n>: session <n>. Terminals send it so on Linux already; on macOS, Option+<n> types a character (¡, ™, £, …) otherwise.";
      keys = map (d: key [ "alt" ] d "\\e${d}") digits;
    }
    {
      note = "Alt+Shift+<n>: the current window moved to session <n>.";
      keys = map (csiU [ "alt" "shift" ] "4") digits;
    }
    {
      note = "Ctrl+Alt+<n>: the current pane moved to window <n>.";
      keys = map (csiU [ "ctrl" "alt" ] "7") digits;
    }
    {
      note = "Ctrl+Alt+Enter and Ctrl+Alt+Shift+Enter: the current window carried to the next and previous session.";
      keys = [
        (key [ "ctrl" "alt" ] "enter" "\\e[13;7u")
        (key [ "ctrl" "alt" "shift" ] "enter" "\\e[13;8u")
      ];
    }
  ];

  # The modifiers in the order both terminals write them.
  order = [
    "cmd"
    "ctrl"
    "alt"
    "shift"
  ];
  modsOf = k: filter (m: elem m k.mods) order;

  # Alacritty matches the key a press types, Shift included: Shift+1 is !, and
  # a letter is written in capitals; a digit alone is Key<n>. But on macOS, it
  # matches a press with Option (Alt) by the key alone, Shift left out
  # (key_without_modifiers, in its input/keyboard.rs): Option+Shift+1 is 1
  # there, and a binding on ! never fires. So a key with Alt and Shift whose
  # Shift types another character gets a line for each: ! for Linux, Key1 for
  # macOS, neither of which the other one reads.
  shifted = {
    "1" = "!";
    "2" = "@";
    "3" = "#";
    "4" = "$";
    "5" = "%";
    "6" = "^";
    "7" = "&";
    "8" = "*";
    "9" = "(";
    "0" = ")";
    grave = "~";
  };
  named = {
    grave = "`";
    tab = "Tab";
    enter = "Return";
    backspace = "Backspace";
    space = "Space";
    escape = "Escape";
  };
  alacrittyMods = {
    cmd = "Command";
    ctrl = "Control";
    alt = "Alt";
    shift = "Shift";
  };
  plainKey = k: named.${k.name} or (if elem k.name digits then "Key${k.name}" else toUpper k.name);
  alacrittyKeys =
    k:
    if elem "shift" k.mods && shifted ? ${k.name} then
      [ shifted.${k.name} ] ++ optional (elem "alt" k.mods) (plainKey k)
    else
      [ (plainKey k) ];
  alacrittyLine =
    k:
    concatMapStringsSep "\n" (
      name:
      "  { key = \"${name}\", mods = \"${
          concatStringsSep "|" (map (m: alacrittyMods.${m}) (modsOf k))
        }\", chars = \"${replaceStrings [ "\\e" ] [ "\\u001B" ] k.send}\" },"
    ) (alacrittyKeys k);

  # kitty matches the key unshifted, its modifiers before it, and send_text
  # reads \x1b and \t as the bytes they name.
  kittyLine =
    k:
    "map ${concatStringsSep "+" (modsOf k ++ [ k.name ])} send_text all ${
      replaceStrings [ "\\e" ] [ "\\x1b" ] k.send
    }";

  render =
    comment: line:
    concatMapStringsSep "\n" (g: "${comment}${g.note}\n${concatMapStringsSep "\n" line g.keys}") groups;
in
{
  inherit groups;
  # The block between alacritty.toml's keys.nix markers.
  alacritty = render "  # " alacrittyLine;
  # An include for kitty.conf.
  kitty =
    "# The keys tmux wants from the terminal it runs in (wrappers/tmux/keys.nix):\n"
    + "# include this from kitty.conf.\n"
    + render "# " kittyLine
    + "\n";
}
