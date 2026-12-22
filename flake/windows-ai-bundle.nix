{ self, lib, systems }:

# Flake outputs for the native Windows AI bundle (home/features/ai/windows-bundle.nix):
#
#   packages.<system>.windows-ai-bundle-<host>  the bundle of every NixOS host on <system> that
#                                               sets aiAgents.windows.enable; built and
#                                               delivered by scripts/windows-apply.sh
#   checks.<system>.windows-ai-bundle-<host>    scans that bundle for what must never reach
#                                               Windows (run by `nix flake check` and
#                                               scripts/check-config.sh)
#
# Built from nixosConfigurations, not homeConfigurations: the MCP servers and catalog skills are
# system options, which a standalone Home Manager configuration does not have.
let
  aiAgentsLib = pkgsOf: import ../hosts/shared/ai-agents-lib.nix { inherit lib; pkgs = pkgsOf; };

  windowsHosts = system: lib.filterAttrs
    (_: host: host.pkgs.stdenv.hostPlatform.system == system && host.config.aiAgents.windows.enable)
    self.nixosConfigurations;

  # The bundle is not part of the system closure, so building it alone would skip the
  # assertions a system evaluation enforces -- including the Windows-eligibility ones in
  # hosts/shared/ai-agents.nix, ai-agent-catalog.nix and agent-instructions.nix. Enforce them
  # here so the bundle fails closed exactly like the host does.
  bundleOf = name: host:
    let
      bundles = builtins.filter (bundle: bundle != null)
        (map (user: user.aiAgentsWindows.bundle) (builtins.attrValues host.config.home-manager.users));
      failed = map (a: a.message) (builtins.filter (a: !a.assertion) host.config.assertions);
    in
    if failed != [ ] then
      throw "windows-ai-bundle-${name}: failed assertions:\n- ${lib.concatStringsSep "\n- " failed}"
    else if builtins.length bundles != 1 then
      throw "windows-ai-bundle-${name}: expected exactly one Home Manager user with a Windows bundle, found ${toString (builtins.length bundles)}."
    else
      builtins.head bundles;

  # Fixed strings from aiAgentsLib.windowsDeniedReferences, plus shapes of credentials and of
  # runtime-only paths of a Nix host (/run/... including sops-nix's /run/user/<uid>/secrets).
  # The eval-time assertions cover instruction sections and SKILL.md; this covers every file.
  scanOf = name: host: bundle:
    let
      pkgs = host.pkgs;
    in
    pkgs.runCommand "windows-ai-bundle-${name}-scan" { } ''
      set -uo pipefail
      fail=0
      printf '%s\n' ${lib.escapeShellArgs (aiAgentsLib pkgs).windowsDeniedReferences} > denied.txt
      if ${pkgs.gnugrep}/bin/grep -rnF -f denied.txt ${bundle}; then
        echo "error: the Windows bundle references Linux-only commands or store paths (above)." >&2
        fail=1
      fi
      if ${pkgs.gnugrep}/bin/grep -rnE \
        -e '\bgh[pousr]_[A-Za-z0-9]{20,}' \
        -e '\bsk-[A-Za-z0-9_-]{20,}' \
        -e '\bxox[abposr]-[A-Za-z0-9-]{10,}' \
        -e '(^|[^A-Za-z0-9_.-])/run/' \
        ${bundle}; then
        echo "error: the Windows bundle contains a credential-shaped string or a /run/ path (above)." >&2
        fail=1
      fi
      links=$(${pkgs.findutils}/bin/find ${bundle} -type l)
      if [ -n "$links" ]; then
        echo "error: the Windows bundle contains symlinks: $links" >&2
        fail=1
      fi
      [ "$fail" -eq 0 ] || exit 1
      touch "$out"
    '';

  perSystem = f: lib.genAttrs systems (system:
    lib.mapAttrs' (name: host: lib.nameValuePair "windows-ai-bundle-${name}" (f name host)) (windowsHosts system));
in
{
  packages = perSystem bundleOf;
  checks = perSystem (name: host: scanOf name host (bundleOf name host));
}
