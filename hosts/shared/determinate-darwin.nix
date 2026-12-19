{ lib, ... }:
let
  caches = (import ./nix-caches.nix).caches;
  # The nixpkgs NixOS module contributes this key on the NixOS hosts; here
  # Determinate owns /etc/nix/nix.conf, so the public cache is declared with
  # the rest.
  cacheNixosOrgKey = "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=";
in
{
  # Determinate Nix, darwin only. Determinate owns /etc/nix/nix.conf, which
  # is why hosts/zoidberg sets nix.enable = false; nix-darwin then writes no
  # nix.conf and applies no nix.settings, so the store policy goes into the
  # file Determinate reads instead. The upstream Nix on the NixOS hosts never
  # reads this file: they get the same policy from ./nix-settings-nixos.nix,
  # and both render ./nix-caches.nix.
  #
  # determinate-nixd's collector, declared rather than left to the installer's
  # default. It keeps 5-20% of the disk free, which is a safety net against a
  # full disk but not a substitute for pruning generations - every retained
  # generation is a live GC root, so the collector cannot reclaim it. Darwin
  # hosts get scheduled generation pruning from ./nix-gc-darwin.nix; the NixOS
  # hosts get theirs from nix.gc in ./nix-settings-nixos.nix.
  environment.etc."determinate/config.json".text = builtins.toJSON {
    garbageCollector.strategy = "automatic";
  };

  environment.etc."nix/nix.custom.conf".text = ''
    lazy-trees = true
    auto-optimise-store = true
    trusted-users = root C.Hessel
    extra-substituters = ${lib.concatMapStringsSep " " (cache: cache.url) (lib.filter (cache: cache.substituter or false) caches)}
    trusted-substituters = ${lib.concatMapStringsSep " " (cache: cache.url) caches}
    trusted-public-keys = ${lib.concatStringsSep " " (map (cache: cache.publicKey) caches ++ [ cacheNixosOrgKey ])}
  '';
}
