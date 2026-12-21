{ config
, pkgs
, lib
, flake
, remapKeys
, ...
}:

let
  hid = {
    capsLock = "30064771129";
    leftControl = "30064771296";
    leftOption = "30064771298";
    leftCommand = "30064771299";
    rightControl = "30064771300";
    rightOption = "30064771302";
    rightCommand = "30064771303";
  };

  modifierPair = src: dst:
    "'<dict><key>HIDKeyboardModifierMappingSrc</key><integer>${src}</integer><key>HIDKeyboardModifierMappingDst</key><integer>${dst}</integer></dict>'";

  modifierArgs = pairs:
    lib.concatStringsSep " \\\n          " (map ({ src, dst }: modifierPair src dst) pairs);

  pair = src: dst: { inherit src dst; };

  builtInCycleMapping = [
    (pair hid.leftCommand hid.leftOption)
    (pair hid.leftOption hid.leftControl)
    (pair hid.leftControl hid.leftCommand)
    (pair hid.rightCommand hid.rightOption)
    (pair hid.rightOption hid.rightControl)
    (pair hid.rightControl hid.rightCommand)
  ];

  externalPcKeyboardMapping = [
    (pair hid.leftControl hid.leftCommand)
    (pair hid.leftCommand hid.leftControl)
    (pair hid.rightControl hid.rightCommand)
    (pair hid.rightCommand hid.rightControl)
  ];

  mxKeysMapping = [
    (pair hid.capsLock hid.capsLock)
  ] ++ builtInCycleMapping;
in
{
  imports = [
    ./hammerspoon
  ];

  home.activation = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    copyKeyBindings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run  cp -f ${./DefaultKeyBinding.dict} ~/Library/KeyBindings/DefaultKeyBinding.dict
    '';
    keyboardModifierMapping = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      ${lib.optionalString remapKeys ''
        # All keyboards default (0:0):
        # 3-cycle for built-in layout: Command -> Option, Option -> Control, Control -> Command
        run /usr/bin/defaults -currentHost write -g com.apple.keyboard.modifiermapping.0-0-0 -array \
          ${modifierArgs builtInCycleMapping}

        # Home-office CHERRY keyboard (046A:00DF -> 1130:223):
        # Ctrl -> Command, Command -> Control (Alt unchanged)
        run /usr/bin/defaults -currentHost write -g com.apple.keyboard.modifiermapping.1130-223-0 -array \
          ${modifierArgs externalPcKeyboardMapping}

        # Office Logitech MX Keys (046D:B35B -> 1133:45915):
        # Raw HID is already native Mac-ordered (Ctrl/Option/Command match labels),
        # unlike the PC-scrambled Cherry keyboard, so it needs the same 3-cycle as
        # the built-in layout, not the Cherry's Ctrl<->Command swap.
        # Caps Lock stays Caps Lock. Command -> Option, Option -> Control, Control -> Command.
        run /usr/bin/defaults -currentHost write -g com.apple.keyboard.modifiermapping.1133-45915-0 -array \
          ${modifierArgs mxKeysMapping}

        # Remove any stale built-in override key.
        run /usr/bin/defaults -currentHost delete -g com.apple.keyboard.modifiermapping.1452-858-0 || true

        run /usr/bin/killall cfprefsd || true
      ''}
    '';
    # With the modifier remap, these macOS system shortcuts shadow keys this
    # setup binds itself, so remapKeys disables them and turning it off
    # enables them again:
    # - 1/2 Cmd(+Shift)+Tab app switcher: physical Ctrl+Tab arrives as Cmd+Tab,
    #   which Hammerspoon turns into Ctrl+Tab (TabSwitch.lua); AltTab owns
    #   Option+Tab window switching.
    # - 32/34 Mission Control, 33/35 App Exposé, 79-82 switching Spaces on
    #   ctrl(-shift)-arrows, which AeroSpace binds to window focus and move.
    # - 64/65 Spotlight on Cmd(+Option)+Space: physical Ctrl+Space is code
    #   completion in the IDEs.
    # - 28/30/184 screenshots on Cmd+Shift+3/4/5: physical Ctrl+Shift+3..5 go to
    #   terminal tabs; Shottr takes screenshots (ScreenshotShortcuts.lua).
    # -dict-add writes only these ids and keeps every other entry of
    # AppleSymbolicHotKeys; writing the whole key (CustomUserPreferences)
    # would reset the rest. Mission Control stays on the F3 key and the
    # trackpad.
    shadowedSystemHotkeys = lib.hm.dag.entryAfter [ "writeBoundary" "keyboardModifierMapping" ] ''
      enabled=${if remapKeys then "false" else "true"}
      for spec in 1:48:1048576 2:48:1179648 \
                  32:126:8650752 33:125:8650752 34:126:8781824 35:125:8781824 \
                  64:49:1048576 65:49:1572864 \
                  28:20:1179648 30:21:1179648 184:23:1179648 \
                  79:123:8650752 80:123:8781824 81:124:8650752 82:124:8781824; do
        IFS=: read -r id key mods <<< "$spec"
        run /usr/bin/defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add "$id" \
          "<dict><key>enabled</key><$enabled/><key>value</key><dict><key>parameters</key><array><integer>65535</integer><integer>$key</integer><integer>$mods</integer></array><key>type</key><string>standard</string></dict></dict>"
      done
      run /System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u
    '';
  };
}
