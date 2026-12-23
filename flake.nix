{
  description = "Home Manager configuration";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixpkgs-unstable";

    nix-darwin.url = "github:LnL7/nix-darwin/master";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix.url = "github:Mic92/sops-nix";

    # AI agent source inputs. Flake input declarations must stay static here;
    # flake/ai-agent-sources.nix groups their typed use sites.
    caveman = {
      url = "github:JuliusBrussee/caveman/v5.1.0";
      flake = false;
    };

    mattpocock-skills = {
      url = "github:mattpocock/skills/v1.3.2";
      flake = false;
    };

    # No upstream tags/releases as of pinning; pinned by commit instead so
    # `nix flake update` cannot move it silently.
    gstack = {
      url = "github:garrytan/gstack/c580561e8a5ac08e6cbdd52c7a0ce521ab6310a5";
      flake = false;
    };

    # No upstream tags/releases as of pinning; pinned by commit instead.
    i-have-adhd = {
      url = "github:ayghri/i-have-adhd/1ecea1993b7fce257ffbd686c070948b5e07eda6";
      flake = false;
    };

    # No upstream tags/releases as of pinning; pinned by commit instead.
    karpathy-skills = {
      url = "github:multica-ai/andrej-karpathy-skills/2c606141936f1eeef17fa3043a72095b4765b9c2";
      flake = false;
    };

    # No upstream tags; releases are per-commit manifest bumps, so pin by commit.
    diagram-design = {
      url = "github:cathrynlavery/diagram-design/6a7f19fcc132b39b126bea90167679b46b14bcc4";
      flake = false;
    };

    # The user's own skills. No upstream tags; pinned by commit, which its
    # ADR 0004 names as the update unit.
    nickolaus-skills = {
      url = "github:Nickolaus/skills/c18129935aa3936023f9580a13b3abfa60cebc7b";
      flake = false;
    };

    serena.url = "github:oraios/serena/v2.1.0";

    codebase-memory-mcp.url = "github:DeusData/codebase-memory-mcp/v0.13.0";

    # Disko for declarative disk management
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Impermanence for tmpfs root
    impermanence = {
      url = "github:nix-community/impermanence";
    };

    # NixOS-WSL for the bender host (NixOS running under WSL2)
    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { self
    , nixpkgs
    , nix-darwin
    , home-manager
    , sops-nix
    , disko
    , impermanence
    , nixos-wsl
    , ...
    }:
    let
      inherit (nixpkgs) lib;
      flakeSystems = [
        "aarch64-darwin"
        "aarch64-linux"
        "x86_64-linux"
      ];
      forAllSystems = lib.genAttrs flakeSystems;
      extraArgs = {
        inherit sops-nix disko impermanence;
        flake = self;
        remapKeys = false;
        # `desktop` gates the Wayland stack from inside `imports`, so it must be
        # supplied as a specialArg by every caller. A module-level default would
        # send the module system through `config._module.args` while `imports`
        # is still being computed, which is infinite recursion.
        desktop = true;
      };
      mkDarwinSystem =
        { system
        , hostModule
        , remapKeys ? false
        }:
        nix-darwin.lib.darwinSystem {
          inherit system;
          specialArgs = extraArgs // {
            inherit remapKeys;
          };
          modules = [
            hostModule
            home-manager.darwinModules.default
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.extraSpecialArgs = extraArgs // {
                inherit remapKeys;
              };
            }
          ];
        };
      mkFarnsworthSystem = system:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = extraArgs;
          modules = [
            ./hosts/farnsworth
            disko.nixosModules.disko
            impermanence.nixosModules.impermanence
            home-manager.nixosModules.default
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.extraSpecialArgs = extraArgs;
              home-manager.users."C.Hessel" = {
                imports = [ ./home/farnsworth.nix ];
              };
            }
          ];
        };
      mkInstaller = system:
        (nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [ ./images/installer.nix ];
        }).config.system.build.isoImage;
      windowsAiBundles = import ./flake/windows-ai-bundle.nix {
        inherit self lib;
        systems = flakeSystems;
      };
      # Standalone Home Manager (non-NixOS Linux, e.g. a plain distro under WSL2).
      # Reuses home/bender.nix with the desktop stack (hyprland/waybar)
      # disabled since there's no Wayland session to run it against.
      mkWslHome = system:
        home-manager.lib.homeManagerConfiguration {
          # `legacyPackages` carries no config, so unlike the NixOS and Darwin
          # hosts this path needs its own allowUnfree for slack and the
          # other unfree packages home/bender.nix pulls in.
          pkgs = import nixpkgs {
            inherit system;
            config.allowUnfree = true;
          };
          extraSpecialArgs = extraArgs // { desktop = false; };
          modules = [ ./home/bender.nix ];
        };
      # bender - NixOS-WSL. No disko/impermanence: WSL2 owns the disk image,
      # and there's no bootloader to configure inside the VM.
      mkWslSystem = system:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = extraArgs // { desktop = false; };
          modules = [
            ./hosts/bender
            nixos-wsl.nixosModules.default
            home-manager.nixosModules.default
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.extraSpecialArgs = extraArgs // { desktop = false; };
              home-manager.users."C.Hessel" = {
                imports = [ ./home/bender.nix ];
              };
            }
          ];
        };
    in
    {
      # macOS configurations
      darwinConfigurations = {
        zoidberg = mkDarwinSystem {
          system = "aarch64-darwin";
          hostModule = ./hosts/zoidberg;
          remapKeys = true;
        };
      };

      # NixOS configurations (Linux support)
      nixosConfigurations = {
        # Farnsworth - Multi-arch development laptop
        # Supports both ARM (primary) and x86_64 (secondary)
        # Build with: nixos-rebuild switch --flake .#farnsworth
        farnsworth = mkFarnsworthSystem "aarch64-linux";

        # Farnsworth x86_64 variant (explicit)
        # Build with: nixos-rebuild switch --flake .#farnsworth-x86
        farnsworth-x86 = mkFarnsworthSystem "x86_64-linux";

        # bender - NixOS-WSL (WSL2 on Windows)
        # Build with: nixos-rebuild switch --flake .#bender
        bender = mkWslSystem "x86_64-linux";

        # bender ARM64 variant (Windows on ARM)
        # Build with: nixos-rebuild switch --flake .#bender-aarch64
        bender-aarch64 = mkWslSystem "aarch64-linux";
      };

      # Standalone Home Manager configurations (non-NixOS Linux, e.g. a plain
      # distro under WSL2, as a fallback to the bender NixOS-WSL host above)
      # Build with: nix run home-manager -- switch --flake .#C.Hessel
      homeConfigurations = {
        "C.Hessel" = mkWslHome "x86_64-linux";
        "C.Hessel-aarch64" = mkWslHome "aarch64-linux";
      };

      # Custom installer ISOs with SSH pre-enabled
      # Build with: nix build .#packages.aarch64-linux.farnsworth-installer
      # Or: nix build .#packages.x86_64-linux.farnsworth-installer
      packages = forAllSystems
        (system:
          (lib.optionalAttrs (system == "aarch64-linux") {
            # ARM (aarch64) installer - for Apple Silicon and ARM laptops
            farnsworth-installer = mkInstaller "aarch64-linux";
          })
          // (lib.optionalAttrs (system == "x86_64-linux") {
            # x86_64 installer - for Intel/AMD systems
            farnsworth-installer = mkInstaller "x86_64-linux";
          })
          # Native Windows AI bundle per WSL host: windows-ai-bundle-<host>
          # Build with: nix build .#windows-ai-bundle-bender (scripts/windows-apply.sh does)
          // windowsAiBundles.packages.${system});

      # Unit tests for the pure helper libraries (hosts/shared/ai-agents-lib.nix,
      # hosts/shared/headroom-lib.nix). `nix flake check` builds these, and
      # scripts/check-config.sh already runs it; never in the pre-commit hook.
      # Plus the Windows AI bundles (flake/windows-ai-bundle.nix), whose build runs their scan, and
      # the switch-time Windows step run against stand-ins (tests/windows-apply-step.nix).
      checks = forAllSystems (system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          # One derivation per library so a failure names the library in
          # `nix flake check`'s error. The builder depends on the whole flake
          # source because the tests import ../hosts/shared/* and
          # headroom-lib.nix imports ./ai-agents-lib.nix; referencing only
          # ${./tests} would copy that directory alone and break both imports.
          unitTests = name: file: pkgs.runCommand "${name}-tests" {
            nativeBuildInputs = [ pkgs.nix-unit ];
          } ''
            # Tests that force a store path need a writable eval store; the
            # sandbox's /nix/store is read-only.
            export HOME="$TMPDIR"
            ${pkgs.nix-unit}/bin/nix-unit \
              --eval-store "local?root=$TMPDIR/eval-store" \
              -I "nixpkgs=${nixpkgs.outPath}" \
              "${self.outPath}/${file}" \
              --arg lib '(import <nixpkgs> { }).lib' \
              --arg pkgs 'import <nixpkgs> { system = "${system}"; }'
            touch "$out"
          '';
        in {
          ai-agents-lib = unitTests "ai-agents-lib" "tests/ai-agents-lib.nix";
          headroom-lib = unitTests "headroom-lib" "tests/headroom-lib.nix";
          windows-apply-step = import ./tests/windows-apply-step.nix { inherit lib pkgs; };
        } // windowsAiBundles.checks.${system});
    };
}
