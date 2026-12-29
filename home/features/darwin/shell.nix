{ config, pkgs, lib, ... }:
lib.mkIf pkgs.stdenv.hostPlatform.isDarwin (
  let
    kiriVmConfig = "${config.home.homeDirectory}/.kiri/vm.json";
  in
  {
    # Give shell- and GUI-launched agents one deterministic local Docker target.
    # Users can override per command with DOCKER_CONTEXT=remote.
    home.sessionVariables.DOCKER_CONTEXT = "kiri";

    # Kiri owns its own LaunchAgent (dev.kiri.daemon) and reads VM sizing from
    # ~/.kiri/vm.json at the next VM start, so sizing is the only lever here.
    # memory_mib is a ceiling, not a reservation: the VM balloons down and
    # sleeps while idle. Merge rather than overwrite, to keep the keys the
    # Settings pane writes alongside these.
    home.activation.kiriVmResources = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      ${pkgs.coreutils}/bin/mkdir -p "$(${pkgs.coreutils}/bin/dirname ${kiriVmConfig})"
      if [ -f ${kiriVmConfig} ]; then
        ${pkgs.jq}/bin/jq '.cpus = 8 | .memory_mib = 16384' ${kiriVmConfig} \
          > ${kiriVmConfig}.hm-tmp \
          && ${pkgs.coreutils}/bin/mv ${kiriVmConfig}.hm-tmp ${kiriVmConfig}
      else
        echo '{"cpus":8,"memory_mib":16384}' > ${kiriVmConfig}
      fi
    '';

    # Expose Kiri's CLI without putting ~/.kiri/bin on PATH: that directory also
    # ships a `docker` binary, and fish prepends fish_user_paths, so the whole
    # directory would shadow the docker-client from home/features/packages.nix.
    home.file.".local/bin/kiri".source =
      config.lib.file.mkOutOfStoreSymlink "/Applications/Kiri.app/Contents/MacOS/kiri";

    # Kiri's installer re-adds ~/.kiri/bin to shell rc files, and its `docker`
    # bundles no plugins. Install Compose and Buildx where every docker CLI
    # looks, so `docker compose` works whichever binary wins on PATH.
    home.file.".docker/cli-plugins/docker-compose".source =
      "${pkgs.docker-compose}/libexec/docker/cli-plugins/docker-compose";
    home.file.".docker/cli-plugins/docker-buildx".source =
      "${pkgs.docker-buildx}/libexec/docker/cli-plugins/docker-buildx";

    # linux/amd64 needs no setup here: Kiri registers Rosetta as the VM's amd64
    # binfmt handler at every VM boot (Rosetta itself is installed by
    # modules/darwin/system), and its `kiri-build` builder hides BuildKit's
    # bundled QEMU so RUN steps go through that handler. `docker buildx ls`
    # still lists only linux/arm64 for `kiri-build`: BuildKit probes amd64 by
    # running a test binary chrooted into an empty directory, and Rosetta
    # cannot start without /proc/self/exe there. Builds with
    # `--platform linux/amd64` work regardless. Do not install QEMU binfmt
    # handlers (tonistiigi/binfmt --install amd64): the kernel uses the newest
    # matching handler, so QEMU would replace Rosetta for every amd64 container
    # until the next VM restart.

    programs.fish = {
      shellAbbrs = {
        "cstatus" = "docker info";
        "cstart" = "open -a Kiri";
        "cstop" = "launchctl bootout gui/(id -u)/dev.kiri.daemon";
      };

      # macOS-specific shell initialization for Homebrew integration
      # This addresses the nix-darwin path ordering issue: https://github.com/LnL7/nix-darwin/issues/122
      shellInit = ''
        # Homebrew environment configuration (macOS only)
        set -gx HOMEBREW_PREFIX "/opt/homebrew";
        set -gx HOMEBREW_CELLAR "/opt/homebrew/Cellar";
        set -gx HOMEBREW_REPOSITORY "/opt/homebrew";
        ! set -q PATH; and set PATH \'\'; set -gx PATH "/opt/homebrew/bin" "/opt/homebrew/sbin" $PATH;
        ! set -q MANPATH; and set MANPATH \'\'; set -gx MANPATH "/opt/homebrew/share/man" $MANPATH;
        ! set -q INFOPATH; and set INFOPATH \'\'; set -gx INFOPATH "/opt/homebrew/share/info" $INFOPATH;

        # Homebrew package-specific paths
        fish_add_path /opt/homebrew/opt/mysql-client/bin
      '';
    };
  }
)
