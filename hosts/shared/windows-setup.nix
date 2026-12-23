{ config, lib, ... }:
let
  inherit (lib) mkEnableOption mkOption types;

  cfg = config.windowsSetup;
in
{
  # Host decisions for the Windows side of a WSL host (modules/windows, hosts/<host>/windows). The
  # mechanism is the Home Manager step in home/features/windows/apply-on-switch.nix; it reads these
  # options through `osConfig`, so hosts without this module (farnsworth, zoidberg, standalone Home
  # Manager) get no step at all.
  options.windowsSetup = {
    applyOnSwitch = mkEnableOption "updating the Windows side of this WSL host on every switch that changes its inputs (install.ps1 -Unattended, run from Home Manager activation)" // {
      default = false;
    };

    checkout = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "/home/alice/.config/nix-dotfiles";
      description = ''
        Absolute path of the checkout this host is usually switched from. The switch deploys the
        git-tracked files of the flake only, so when this checkout is at the revision being
        switched to, activating a new generation lists install.ps1 and files under modules/windows
        or hosts/<host>/windows that git does not track in a warning ("untracked, not deployed").
        Null skips that warning.
      '';
    };
  };

  config.assertions = [
    {
      assertion = !cfg.applyOnSwitch || (config.wsl.enable or false);
      message = "windowsSetup.applyOnSwitch needs wsl.enable: the Windows side is reached through WSL interop.";
    }
    {
      assertion = cfg.checkout == null || lib.hasPrefix "/" cfg.checkout;
      message = "windowsSetup.checkout must be an absolute path or null.";
    }
  ];
}
