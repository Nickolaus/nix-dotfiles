{ lib }:

# VS Code-family keybindings for the integrated terminal, generated from
# home/features/terminals/terminal-keys.nix: on macOS the physical Ctrl key is
# `cmd` (modifier remap), and inside the terminal it acts as the shell's Ctrl.
let
  terminalKeys = import ../../terminals/terminal-keys.nix;

  letters = lib.stringToCharacters "abcdefghijklmnopqrstuvwxyz";
  # The control character a Ctrl+<letter> chord sends (Ctrl+A = U+0001, ...).
  controlChar = letter:
    let index = lib.lists.findFirstIndex (l: l == letter) null letters + 1;
    in builtins.fromJSON ''"\u00${lib.fixedWidthString 2 "0" (lib.toHexString index)}"'';

  inTerminal = "terminalFocus";
  sendSequence = key: text: when: {
    inherit key when;
    command = "workbench.action.terminal.sendSequence";
    args = { inherit text; };
  };

  esc = builtins.fromJSON ''"\u001b"'';
  sendTexts = {
    home = "${esc}[H";
    end = "${esc}[F";
    "alt+backspace" = "${esc}${builtins.fromJSON ''"\u007f"''}";
    "alt+d" = "${esc}d";
  };
  # Physical chord -> VS Code key on macOS: ctrl is cmd, alt stays alt.
  vscodeKey = chord: lib.replaceStrings [ "ctrl+" ] [ "cmd+" ] chord;
in
[
  # Copy and clear, as Windows does on Ctrl+C, so the next Ctrl+C interrupts.
  # Commands: https://code.visualstudio.com/docs/terminal/basics
  {
    key = "cmd+c";
    command = "workbench.action.terminal.copyAndClearSelection";
    when = "${inTerminal} && terminalTextSelected";
  }
  (sendSequence "cmd+c" (controlChar "c") "${inTerminal} && !terminalTextSelected")
  {
    key = "cmd+shift+c";
    command = "workbench.action.terminal.copySelection";
    when = "${inTerminal} && terminalTextSelected";
  }
  {
    key = "cmd+shift+v";
    command = "workbench.action.terminal.paste";
    when = inTerminal;
  }
  (sendSequence "cmd+left" "${esc}[1;5D" inTerminal)
  (sendSequence "cmd+right" "${esc}[1;5C" inTerminal)
]
++ map (letter: sendSequence "cmd+${letter}" (controlChar letter) inTerminal) terminalKeys.editorTerminalLetters
++ lib.mapAttrsToList (chord: sent: sendSequence (vscodeKey chord) sendTexts.${sent} inTerminal) terminalKeys.sends
