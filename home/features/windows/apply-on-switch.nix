{ config, flake, lib, osConfig ? { }, pkgs, ... }:

# Updates the Windows side of a WSL host (install.ps1 + modules/windows + hosts/<host>/windows,
# and the AI bundle) as part of `nixos-rebuild switch`, on a host that sets
# windowsSetup.applyOnSwitch (hosts/shared/windows-setup.nix). Everywhere else -- farnsworth,
# zoidberg, the standalone homeConfigurations -- this module adds nothing.
#
# What it runs is `install.ps1 -Unattended`, from the Nix store copy of exactly the files this
# generation was built from. -Unattended only updates an existing install (the first one, and the
# first AI deployment, stay `scripts/windows-apply.sh`), skips while the scheduled health check
# still runs after a short wait, and ends by starting that task, whose `-Notify` toast is the
# feedback on Windows. The shell itself is home/lib/windows-apply-step.nix. See
# modules/windows/README.md (On switch).
#
# Facts this rests on (DOC-9):
# - On NixOS, Home Manager activation runs in the system unit home-manager-<user>.service at every
#   boot and on every switch (observed on bender: oneshot, WantedBy=multi-user.target,
#   TimeoutStartSec=5m, output only in the journal under SyslogIdentifier hm-activate-<user>;
#   home-manager nixos/default.nix). `$NIXOS_ACTION` does not reach it (observed), so a new
#   configuration is told from a mere boot by the generation: activation-init.sh sets `newGenPath`
#   to the generation being activated and `oldGenPath` to the current one when there is one
#   (home-manager modules/lib-bash/activation-init.sh, setupVars), and home-environment.nix
#   decides whether to switch the profile with the same comparison. The first boot after
#   `nixos-rebuild boot` activates a new generation, so it counts as a switch.
# - The unit is ordered before systemd-user-sessions.service (home-manager nixos/default.nix), so
#   the time limits of the step add up to less than its TimeoutStartSec.
# - DRY_RUN is set for `home-manager switch --dry-run` style runs and `run` only echoes then
#   (home-manager lib/bash/home-manager.sh, run; activation-init.sh).
# - The unit's environment has neither WSL_INTEROP nor /mnt/c on PATH (observed), so everything is
#   called by absolute path. powershell.exe still starts through the WSLInterop binfmt handler
#   without WSL_INTEROP (observed: `env -i .../powershell.exe` works), and NixOS-WSL links
#   /bin/wslpath to /init (NixOS-WSL modules/wsl-distro.nix, wsl.extraBin).
# - Killing the Linux side of an interop call (TERM or KILL) ended the Windows powershell.exe as
#   well (observed); install.ps1 -Unattended has its own, shorter deadline for anything it starts.
let
  cfg = osConfig.windowsSetup or { };
  enabled = pkgs.stdenv.hostPlatform.isLinux && (cfg.applyOnSwitch or false);

  hostName = osConfig.networking.hostName;
  repoRoot = ../../..;

  # Only what install.ps1 reads. The flake source holds git-tracked files only, so untracked files
  # never reach Windows this way (the step warns about them).
  src = lib.fileset.toSource {
    root = repoRoot;
    fileset = lib.fileset.unions [
      (repoRoot + "/install.ps1")
      (repoRoot + "/modules/windows")
      (lib.fileset.maybeMissing (repoRoot + "/hosts/${hostName}/windows"))
    ];
  };

  bundle = config.aiAgentsWindows.bundle;
  bundleContent = config.aiAgentsWindows.bundleContent;

  # A dirty tree is deployed as it is in the generation and labelled `<rev>-dirty`.
  rev = flake.shortRev or flake.dirtyShortRev or "unknown";
  fullRev = flake.rev or flake.dirtyRev or "";

  automountRoot = lib.removeSuffix "/" osConfig.wsl.wslConf.automount.root;
  powershell = "${automountRoot}/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe";

  step = import ../../lib/windows-apply-step.nix { inherit lib; };
in
{
  # After linkGeneration as well as writeBoundary (STATE-6): this is the slowest step and touches
  # nothing on the Linux side, so the Linux home is completely switched before it starts, and a
  # Windows side that hangs until the unit's TimeoutStartSec cannot leave the Linux side half done.
  config = lib.mkIf enabled {
    home.activation.windowsApply = lib.hm.dag.entryAfter [ "writeBoundary" "linkGeneration" ] (step {
      inherit src rev fullRev hostName powershell;
      bundle = if bundle == null then "" else "${bundle}";
      bundleContent = if bundleContent == null then "" else "${bundleContent}";
      checkout = if cfg.checkout or null == null then "" else cfg.checkout;
      timeout = "${pkgs.coreutils}/bin/timeout";
      git = "${pkgs.git}/bin/git";
    });
  };
}
