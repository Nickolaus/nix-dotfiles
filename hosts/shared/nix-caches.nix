# Binary caches shared by every host, on top of cache.nixos.org, which each
# platform's own Nix configuration already provides.
#
# One definition for both platform files: determinate-darwin.nix renders it
# into /etc/nix/nix.custom.conf and nix-settings-nixos.nix into nix.settings.
# Neither restates a URL or key, so the two cannot drift.
#
# `substituter = true` marks a cache Nix uses by default. Every cache here is
# trusted, so a user can opt into any of them with --substituters; Nix refuses
# a substituter it holds no public key for, which is why every key is declared
# even where only one cache is a default.
{
  caches = [
    {
      url = "https://cachix.cachix.org";
      publicKey = "cachix.cachix.org-1:eWNHQldwUO7G2VkjpnjDbWwy4KQ/HNxht7H4SSoMckM=";
    }
    {
      url = "https://nixpkgs.cachix.org";
      publicKey = "nixpkgs.cachix.org-1:q91R6hxbwFvDqTSDKwDAV4T5PxqXGxswD8vhONFMeOE=";
    }
    {
      url = "https://devenv.cachix.org";
      publicKey = "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw=";
      substituter = true;
    }
  ];
}
