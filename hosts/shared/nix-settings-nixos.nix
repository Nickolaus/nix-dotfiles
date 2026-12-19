{ lib, ... }:
let
  caches = (import ./nix-caches.nix).caches;
in
{
  # Store policy for the NixOS hosts (farnsworth, bender), which run the
  # nixpkgs Nix. Upstream Nix never reads the Determinate-only
  # /etc/nix/nix.custom.conf that ./determinate-darwin.nix writes, so the same
  # policy is declared here through nix.settings; the cache list comes from
  # ./nix-caches.nix so the two files cannot drift.
  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    trusted-users = [ "root" "C.Hessel" ];
    auto-optimise-store = true;

    # Binary cache configuration. Plain `substituters` merges with the nixpkgs
    # module's own cache.nixos.org entry and with a host's list; mkForce here
    # would drop that entry.
    substituters = map (cache: cache.url) (lib.filter (cache: cache.substituter or false) caches);
    # Every key, not only the default substituters': a user may opt into any
    # trusted cache with --substituters, and Nix refuses one it has no key for.
    trusted-public-keys = map (cache: cache.publicKey) caches;
  };

  # Garbage collection. Retained generations are live GC roots, so this
  # retention is the upper bound on what the store can ever reclaim.
  # Matches the 45d retention used by scripts/update-system.sh.
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 45d";
  };
}
