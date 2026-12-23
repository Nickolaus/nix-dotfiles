{ self, lib, systems }:

# Flake outputs for the native Windows AI bundle (home/features/ai/windows-bundle.nix):
#
#   packages.<system>.windows-ai-bundle-<host>  the bundle of every NixOS host on <system> that
#                                               sets aiAgents.windows.enable; built and
#                                               delivered by scripts/windows-apply.sh
#   checks.<system>.windows-ai-bundle-<host>    the same bundle, so `nix flake check` and
#                                               scripts/check-config.sh build it; building it
#                                               runs the scan for what must never reach Windows
#                                               (scanScript in windows-bundle.nix), so no
#                                               unscanned bundle can be delivered
#
# Both are the delivered bundle (aiAgentsWindows.bundle, manifest with repoRev). Its
# revision-free twin aiAgentsWindows.bundleContent is only a change key for the switch-time
# Windows apply (home/features/windows/apply-on-switch.nix) and is built as its input.
#
# Built from nixosConfigurations, not homeConfigurations: the MCP servers and catalog skills are
# system options, which a standalone Home Manager configuration does not have.
let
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

  perSystem = f: lib.genAttrs systems (system:
    lib.mapAttrs' (name: host: lib.nameValuePair "windows-ai-bundle-${name}" (f name host)) (windowsHosts system));

  bundlesBySystem = perSystem bundleOf;
in
{
  packages = bundlesBySystem;
  checks = bundlesBySystem;
}
