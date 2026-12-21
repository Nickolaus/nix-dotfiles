{ pkgs, lib, ... }:
let
  terminalKeys = import ../terminal-keys.nix;
  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;

  # The physical Ctrl key as WezTerm receives it: Command on macOS (modifier
  # remap), Ctrl elsewhere.
  physicalMods = { ctrl = if isDarwin then "CMD" else "CTRL"; shift = "SHIFT"; alt = "ALT"; };
  sentMods = { ctrl = "CTRL"; shift = "SHIFT"; alt = "ALT"; };

  keyNames = {
    left = "LeftArrow";
    right = "RightArrow";
    up = "UpArrow";
    down = "DownArrow";
    home = "Home";
    end = "End";
    page_up = "PageUp";
    page_down = "PageDown";
    backspace = "Backspace";
    delete = "phys:Delete";
    enter = "Enter";
    space = "Space";
    tab = "Tab";
    equal = "=";
    plus = "+";
    minus = "-";
  }
  # Digits by physical key: with Shift they produce symbols (`!`, and layout
  # dependent ones on German keyboards), which a character binding never matches.
  // lib.genAttrs [ "0" "1" "2" "3" "4" "5" "6" "7" "8" "9" ] (n: "phys:${n}");

  parseChord = mods: chord:
    let parts = lib.splitString "+" chord;
    in {
      key = keyNames.${lib.last parts} or (lib.last parts);
      mods = if lib.init parts == [ ] then "NONE" else lib.concatMapStringsSep "|" (m: mods.${m}) (lib.init parts);
    };

  boundChords = builtins.attrNames terminalKeys.actions ++ builtins.attrNames terminalKeys.sends;

  actionEntries = lib.mapAttrsToList
    (chord: action: parseChord physicalMods chord // { inherit action; })
    terminalKeys.actions;

  sendEntries = lib.mapAttrsToList
    (chord: sent:
      let target = parseChord sentMods sent;
      in parseChord physicalMods chord // { send_key = lib.removePrefix "phys:" target.key; send_mods = target.mods; })
    terminalKeys.sends;

  # Only macOS needs these: elsewhere the physical Ctrl already is Ctrl.
  passthroughEntries = lib.optionals isDarwin (lib.concatMap
    (key: lib.concatMap
      (prefix:
        let chord = "${prefix}+${key}";
        in lib.optional (!(builtins.elem chord boundChords))
          (parseChord physicalMods chord // {
            send_key = lib.removePrefix "phys:" (parseChord sentMods chord).key;
            send_mods = (parseChord sentMods chord).mods;
            # Fills only chords WezTerm's own defaults leave free.
            fill = true;
          }))
      [ "ctrl" "ctrl+shift" "ctrl+alt" ])
    terminalKeys.passthroughKeys);

  # Generated from terminal-keys.nix; wezterm.lua turns each entry into a key
  # assignment.
  terminalKeysLua = "return " + lib.generators.toLua { } (actionEntries ++ sendEntries ++ passthroughEntries) + "\n";
in
{
  home.packages = with pkgs; [
    wezterm
  ];

  home.file = {
    ".config/wezterm/wezterm.lua".source = ./wezterm.lua;
    ".config/wezterm/terminal-keys.lua".text = terminalKeysLua;
  };
}
