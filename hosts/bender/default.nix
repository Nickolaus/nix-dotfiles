{ config, pkgs, lib, ... }:

# NixOS-WSL host - bender
# NixOS-WSL supplies boot/disk/interop for the WSL2 VM directly, so unlike
# farnsworth this host has no disko, hardware, hyprland, or impermanence
# modules - there's no physical disk, GPU, or Wayland session to configure.

{
  imports = [
    ../shared/ai-agents-default.nix
    ../shared/determinate.nix
    ../shared/fonts.nix
  ];

  wsl.enable = true;
  wsl.defaultUser = "C.Hessel";
  wsl.docker-desktop.enable = true;

  system.stateVersion = "26.05";
  networking.hostName = "bender";

  nixpkgs.config.allowUnfree = true;

  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    trusted-users = [ "root" "C.Hessel" ];
  };

  # Retained generations are live GC roots, so without this the store grows
  # monotonically and determinate-nixd finds nothing it is allowed to delete.
  # Matches the 45d retention used by scripts/update-system.sh.
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 45d";
  };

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
