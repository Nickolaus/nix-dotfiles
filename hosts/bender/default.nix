{ config, pkgs, lib, ... }:

# NixOS-WSL host - bender
# NixOS-WSL supplies boot/disk/interop for the WSL2 VM directly, so unlike
# farnsworth this host has no disko, hardware, hyprland, or impermanence
# modules - there's no physical disk, GPU, or Wayland session to configure.

{
  imports = [
    ../shared/ai-agents-default.nix
    ../shared/nix-settings-nixos.nix
    ../shared/fonts.nix
    ../shared/windows-setup.nix
  ];

  wsl.enable = true;
  wsl.defaultUser = "C.Hessel";
  wsl.docker-desktop.enable = true;

  # Claude Code and Codex also run natively on this machine's Windows side: render their
  # instructions, skills and MCP servers into the bundle scripts/windows-apply.sh delivers
  # (flake output windows-ai-bundle-bender, deployed by modules/windows/ai).
  aiAgents.windows.enable = true;

  # Every `nixos-rebuild switch` that changes the Windows inputs (modules/windows,
  # hosts/bender/windows, the AI bundle) also updates the existing Windows install
  # (home/features/windows/apply-on-switch.nix). The first install and the first AI
  # deployment stay manual: scripts/windows-apply.sh.
  windowsSetup.applyOnSwitch = true;
  windowsSetup.checkout = "/home/C.Hessel/.config/nix-dotfiles";

  system.stateVersion = "26.05";
  networking.hostName = "bender";

  nixpkgs.config.allowUnfree = true;

  users.users."C.Hessel" = {
    isNormalUser = true;
    description = "C.Hessel";
    extraGroups = [ "wheel" ];
    shell = pkgs.fish;
  };
  programs.fish.enable = true;
  # Orca's remote runtime ships a generic-Linux dynamically linked Node
  # binary (not a Nix build); nix-ld supplies the FHS-style dynamic linker
  # it expects. See https://nix.dev/permalink/stub-ld
  programs.nix-ld.enable = true;
  # A generic-Linux GUI binary run through nix-ld above (game engines,
  # anything needing a window/GL/Vulkan) has nothing to dynamically link its
  # display driver against: NixOS-WSL ships no X11/Wayland/GL/Vulkan
  # libraries by default. Host-level, not project-level -- a project's own
  # flake/shell can't supply libraries a foreign binary loads via nix-ld's
  # own loader.
  programs.nix-ld.libraries = with pkgs; [
    fontconfig
    libxkbcommon
    libGL
    vulkan-loader
    wayland
    libx11
    libxcursor
    libxext
    libxfixes
    libxi
    libxinerama
    libxrandr
    libxrender
    libxcb
  ];
  # NixOS-WSL's wsl-distro.nix sets this to `false` at mkDefault priority, so a
  # mkDefault here would collide instead of winning. Requiring the password
  # keeps an unattended process inside the VM from escalating silently.
  security.sudo.wheelNeedsPassword = lib.mkForce true;

  environment.systemPackages = with pkgs; [
    vim
    git
    wget
    curl
    htop
  ];
}
