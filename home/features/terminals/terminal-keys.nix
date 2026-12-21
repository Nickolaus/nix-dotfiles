# Terminal key semantics, the one source every terminal renderer reads.
#
# Chords name *physical* keys as on a PC keyboard: `ctrl` is the physical
# Ctrl key. On macOS the modifier remap (home/features/darwin/keybindings)
# delivers it as Command, so each renderer turns it back into the terminal's
# own Ctrl. Inside a terminal the result follows the Windows Terminal model:
# physical Ctrl+<key> is the shell's Ctrl+<key>, except Ctrl+C (copy when text
# is selected, else interrupt) and Ctrl+V (paste). Tab and window actions use
# the Linux/WezTerm defaults (Ctrl+Shift+T, Ctrl+Shift+1..9, ...), so the same
# keys work on the Linux hosts.
let
  letters = [ "a" "b" "c" "d" "e" "f" "g" "h" "i" "j" "k" "l" "m" "n" "o" "p" "q" "r" "s" "t" "u" "v" "w" "x" "y" "z" ];
  digits = [ "1" "2" "3" "4" "5" "6" "7" "8" "9" ];

  actions = {
    "ctrl+c" = "copy_or_interrupt";
    "ctrl+v" = "paste";
    "ctrl+shift+c" = "copy";
    "ctrl+shift+v" = "paste";
    "ctrl+shift+t" = "new_tab";
    "ctrl+shift+n" = "new_window";
    "ctrl+shift+w" = "close_tab";
    "ctrl+tab" = "next_tab";
    "ctrl+shift+tab" = "previous_tab";
    "ctrl+page_down" = "next_tab";
    "ctrl+page_up" = "previous_tab";
    "ctrl+shift+f" = "find";
    "ctrl+shift+p" = "command_palette";
    "ctrl+shift+k" = "clear_scrollback";
    "ctrl+equal" = "font_increase";
    "ctrl+plus" = "font_increase";
    "ctrl+minus" = "font_decrease";
    "ctrl+0" = "font_reset";
  } // builtins.listToAttrs (map (n: { name = "ctrl+shift+${n}"; value = "goto_tab:${n}"; }) digits);
in
{
  inherit actions;

  # Chords that send a different key than their own, so line editing matches
  # the system text fields (DefaultKeyBinding.dict) and Windows. Line start/end
  # send Home/End, not Ctrl-A/Ctrl-E: Ctrl-A is the tmux prefix.
  sends = {
    "ctrl+alt+left" = "home";
    "ctrl+alt+right" = "end";
    "ctrl+backspace" = "alt+backspace";
    "ctrl+delete" = "alt+d";
  };

  # Keys whose ctrl, ctrl+shift and ctrl+alt chords reach the shell as real
  # Ctrl chords in WezTerm, which binds each chord not already in `actions` or
  # `sends`. Ghostty remaps the modifier itself and needs no list.
  passthroughKeys = letters ++ digits ++ [
    "space"
    "left"
    "right"
    "up"
    "down"
    "home"
    "end"
    "enter"
    "["
    "]"
    "\\"
    "/"
    ","
    "."
    ";"
    "'"
    "`"
  ];

  # The Ctrl letters a VS Code-family integrated terminal sends to the shell.
  # As on Linux, the editor keeps the rest (Ctrl+P, Ctrl+B, the Ctrl+K chords,
  # ...); Ctrl+H stays macOS's Hide, which the menu takes first.
  editorTerminalLetters = [ "a" "d" "e" "l" "r" "u" "w" "y" "z" ];
}
