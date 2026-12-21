{ pkgs, lib, ... }:
let
  terminalKeys = import ../terminal-keys.nix;

  # Digits by physical key (Shift turns them into symbols); `=`, `+` and `-`
  # by character, so they follow the keyboard layout.
  keyNames = {
    left = "arrow_left";
    right = "arrow_right";
    up = "arrow_up";
    down = "arrow_down";
    equal = "=";
    plus = "+";
    minus = "-";
  } // builtins.listToAttrs (map (n: { name = n; value = "digit_${n}"; }) [ "0" "1" "2" "3" "4" "5" "6" "7" "8" "9" ]);

  chordName = chord:
    let parts = lib.splitString "+" chord;
    in lib.concatStringsSep "+" (lib.init parts ++ [ (keyNames.${lib.last parts} or (lib.last parts)) ]);

  actionNames = {
    copy = "copy_to_clipboard";
    paste = "paste_from_clipboard";
    new_tab = "new_tab";
    new_window = "new_window";
    close_tab = "close_tab";
    next_tab = "next_tab";
    previous_tab = "previous_tab";
    find = "start_search";
    command_palette = "toggle_command_palette";
    clear_scrollback = "clear_screen";
    font_increase = "increase_font_size:1";
    font_decrease = "decrease_font_size:1";
    font_reset = "reset_font_size";
  };

  # `performable:` applies the binding only when the action can run (text is
  # selected); otherwise the chord goes to the shell, i.e. ^C after the remap
  # (https://ghostty.org/docs/config/keybind).
  actionBinding = chord: action:
    if action == "copy_or_interrupt" then "performable:${chordName chord}=copy_to_clipboard"
    else if lib.hasPrefix "goto_tab:" action then "${chordName chord}=${action}"
    else "${chordName chord}=${actionNames.${action}}";

  sendTexts = {
    home = ''csi:H'';
    end = ''csi:F'';
    "alt+backspace" = ''text:\x1b\x7f'';
    "alt+d" = ''esc:d'';
  };
in
lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
  # Ghostty comes from the Homebrew cask (nixpkgs has no darwin build).
  programs.ghostty = {
    enable = true;
    package = null;
    # The macOS defaults bind Command, which the modifier remap puts on the
    # physical Ctrl key; drop them so the menu does not take Ctrl+Q, Ctrl+W, ...
    # Hide, Hide Others and Minimize are fixed in Ghostty's menu file instead,
    # so they are moved off ⌘H/⌥⌘H/⌘M below.
    clearDefaultKeybinds = true;
    settings = {
      # Inside Ghostty only, the physical Ctrl key (macOS Command after the
      # remap) is the terminal's Ctrl; see home/features/terminals/terminal-keys.nix.
      key-remap = [ "super=ctrl" ];
      # Left Option is Alt/Meta, right Option types characters (AltGr).
      macos-option-as-alt = "left";
      # Ctrl+C copies only while text is selected; clear it so the next Ctrl+C
      # interrupts again.
      selection-clear-on-copy = true;
      keybind =
        lib.mapAttrsToList actionBinding terminalKeys.actions
        ++ lib.mapAttrsToList (chord: sent: "${chordName chord}=${sendTexts.${sent}}") terminalKeys.sends
        # Ghostty-only features, on Ghostty's Linux default keys.
        ++ [
          "shift+page_up=scroll_page_up"
          "shift+page_down=scroll_page_down"
          "shift+home=scroll_to_top"
          "shift+end=scroll_to_bottom"
          "performable:escape=end_search"
          "ctrl+shift+a=select_all"
          "ctrl+shift+o=new_split:right"
          "ctrl+shift+e=new_split:down"
          "ctrl+shift+i=inspector:toggle"
          "ctrl+shift+comma=reload_config"
          "ctrl+shift+q=quit"
        ];
    };
  };

  # macOS menu items with fixed shortcuts fire before Ghostty's key-remap
  # (ghostty +show-config --docs, `key-remap`): give them shortcuts no key
  # produces, so physical Ctrl+H / Ctrl+Alt+H / Ctrl+M reach the shell.
  targets.darwin.defaults."com.mitchellh.ghostty".NSUserKeyEquivalents = {
    "Hide Ghostty" = "@^~$h";
    "Hide Others" = "@^~$o";
    "Minimize" = "@^~$m";
  };
}
