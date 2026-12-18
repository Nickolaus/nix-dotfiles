{ pkgs, lib, flake, ... }:
lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
  home.packages = with pkgs; [
    # ═══════════════════════════════════════════════════════════════════════════
    # 📦 DEVELOPMENT TOOLS (Darwin-specific)
    # ═══════════════════════════════════════════════════════════════════════════
    devenv # Development environment (from nixpkgs)

    # ═══════════════════════════════════════════════════════════════════════════
    # 🔐 SECURITY & SECRETS MANAGEMENT
    # ═══════════════════════════════════════════════════════════════════════════

    # ═══════════════════════════════════════════════════════════════════════════
    # 💬 COMMUNICATION & COLLABORATION
    # ═══════════════════════════════════════════════════════════════════════════
    # slack # Managed by Microsoft Company Portal

    # ═══════════════════════════════════════════════════════════════════════════
    # 🤖 AI & PRODUCTIVITY TOOLS
    # ═══════════════════════════════════════════════════════════════════════════
    # chatgpt # DMG source URL unreliable, install via Homebrew
    # raycast # Managed as a Homebrew cask: it self-updates and its hotkey,
    # App Intents and Accessibility grants need a bundle path that survives
    # upgrades (see ../../../modules/darwin/brew).
    # ═══════════════════════════════════════════════════════════════════════════
    # 💻 DEVELOPMENT ENVIRONMENTS & IDEs
    # ═══════════════════════════════════════════════════════════════════════════
    # hoppscotch, bruno, insomnia: Homebrew casks (../../../modules/darwin/brew).
    # Large self-updating apps; as Nix packages Home Manager re-checksums and
    # copies each bundle into ~/Applications on every switch.

    # ═══════════════════════════════════════════════════════════════════════════
    # 🎨 DESIGN & CREATIVE TOOLS
    # ═══════════════════════════════════════════════════════════════════════════
    # Add macOS design tools here (Figma, Sketch alternatives, etc.)

    # ═══════════════════════════════════════════════════════════════════════════
    # 📱 MOBILE DEVELOPMENT (macOS)
    # ═══════════════════════════════════════════════════════════════════════════
    # Add iOS development tools here (if available in nixpkgs)

    # ═══════════════════════════════════════════════════════════════════════════
    # 🛠️ SYSTEM UTILITIES (macOS)
    # ═══════════════════════════════════════════════════════════════════════════
    # betterdisplay: Homebrew cask, as above.
    # Screenshot functionality: Shottr is installed via Homebrew and triggered by Hammerspoon shortcuts.
    # Add macOS-specific utilities here

    # ═══════════════════════════════════════════════════════════════════════════
    # 📊 PRODUCTIVITY & OFFICE
    # ═══════════════════════════════════════════════════════════════════════════
    # obsidian: Homebrew cask, as above.

    # ═══════════════════════════════════════════════════════════════════════════
    # 🎵 MULTIMEDIA & ENTERTAINMENT
    # ═══════════════════════════════════════════════════════════════════════════
    # spotify: Homebrew cask, as above.

    # ═══════════════════════════════════════════════════════════════════════════
    # 🌐 BROWSERS & WEB TOOLS
    # ═══════════════════════════════════════════════════════════════════════════
    # Add macOS-specific browsers or web development tools

    # ═══════════════════════════════════════════════════════════════════════════
    # 🔧 DEVELOPMENT TOOLS (macOS-specific builds)
    # ═══════════════════════════════════════════════════════════════════════════
    # Add macOS-specific development utilities

    # ═══════════════════════════════════════════════════════════════════════════
    # 🎮 GAMES & ENTERTAINMENT
    # ═══════════════════════════════════════════════════════════════════════════
    # Add games or entertainment apps
  ];
}
