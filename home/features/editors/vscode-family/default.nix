{ lib, pkgs, ... }:
let
  # VS Code-based editors installed outside Nix, by the name of their user data
  # directory under ~/Library/Application Support. Each gets the same managed
  # keybindings.json; add an editor here to give it the same keys.
  editors = [
    "Code" # Visual Studio Code
    "Cursor" # Grok Build (Cursor fork)
  ];

  keybindings =
    import ./editor-keybindings.nix
    ++ import ./terminal-keybindings.nix { inherit lib; };
in
lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
  # Read-only links: add shortcuts to editor-keybindings.nix, not in the UI.
  home.file = lib.listToAttrs (map
    (dir: lib.nameValuePair "Library/Application Support/${dir}/User/keybindings.json" {
      text = builtins.toJSON keybindings;
    })
    editors);
}
