{ config, lib, pkgs, ... }:

let
  inherit (lib) filterAttrs mkIf mkMerge optionalAttrs;

  aiAgentsLib = import ./ai-agents-lib.nix { inherit lib pkgs; };
  cfg = config.aiAgents;

  opencodeActive = cfg.enable && cfg.targets.opencode.enable;

  enabledMcpServers =
    filterAttrs (_: server: server.enabled && builtins.elem "opencode" server.targets) cfg.mcpServers;

  # `mcp.servers.<name>` with `local`/`remote` types is the v2 layout (V2 no longer places
  # server names directly under `mcp`: opencode.ai/docs/mcp-servers #config; confirmed
  # against the installed 2.5.1, whose `opencode.config.mcp` plugin reads exactly
  # `info.mcp?.servers`). v1 reads a different, incompatible shape and has no system config
  # directory at all, so rather than write a file no OpenCode would understand, the
  # assertion below stops evaluation for anything older.
  opencodeMajor =
    lib.toInt (builtins.head (lib.splitString "." (lib.removePrefix "v" pkgs.opencode.version)));

  renderOpenCodeMcpServer = name: rawServer:
    let
      server = aiAgentsLib.effectiveServerFor "opencode" rawServer;
      # The npx/uvx launchers and the isolated-working-directory wrapper
      # (renderStdioCommand) are already one executable each; OpenCode wants argv as an
      # array, never a shell string (opencode.ai/docs/mcp-servers #local).
      command = (aiAgentsLib.renderStdioCommand name server).command;
    in
    (if aiAgentsLib.isUrlTransport server then
      {
        type = "remote";
        url = server.url;
      }
      // optionalAttrs (server.headers != { } || server.bearerTokenEnvVar != null) {
        # `{env:NAME}` is OpenCode's own config-string substitution. It is resolved by
        # whichever process loads the config -- the v2 background service, not the shell
        # `opencode mcp list` was typed in (opencode.ai/docs/cli/commands #opencode-service).
        headers = server.headers // optionalAttrs (server.bearerTokenEnvVar != null) {
          Authorization = "Bearer {env:${server.bearerTokenEnvVar}}";
        };
      }
      // optionalAttrs (server.bearerTokenEnvVar != null) {
        # A header-credentialed server must not fall back to OAuth discovery when the
        # header is rejected (e.g. the env var is unset in the service): upstream
        # documents `oauth: false` for exactly "exclusively uses an API key or another
        # header credential" (opencode.ai/docs/mcp-servers #remote).
        oauth = false;
      }
    else
      {
        type = "local";
        command = [ command ] ++ server.args;
      }
      // optionalAttrs (server.env != { }) {
        # `environment` is added on top of what OpenCode itself inherited, so
        # `inheritEnv` names need nothing rendered here (same as Claude Code's session env).
        environment = server.env;
      })
    // optionalAttrs (server.startupTimeoutSec != null) {
      # Per-server startup timeout in milliseconds (opencode.ai/docs/mcp-servers #timeouts).
      timeout.startup = server.startupTimeoutSec * 1000;
    };

  systemConfig = {
    "$schema" = "https://opencode.ai/config.json";
    mcp.servers = lib.mapAttrs renderOpenCodeMcpServer enabledMcpServers;
  };

  # A derivation, not builtins.toFile: the rendered entries name executables by store
  # path (npx, uvx, the scoped wrappers), and files made with builtins.toFile may not
  # reference derivations.
  systemConfigFile = pkgs.writeText "opencode-system-config.json" (builtins.toJSON systemConfig);

  # Linux system config directory (opencode.ai/docs/config #locations): every user on the
  # machine reads it, and `environment.etc` diffs and removes stale entries for us.
  linuxSystemConfigPath = "opencode/opencode.json";

  # macOS system config directory from the same upstream table. Unlike the Linux branch,
  # which uses `environment.etc`, this is a plain `ln -sfn` through
  # `system.activationScripts`, which has no stale-entry tracking -- so the script always
  # runs and removes the file when the feature is off, instead of leaving a symlink
  # dangling at a garbage-collected store path (same reasoning as claude-code.nix).
  darwinSystemConfigDir = "/Library/Application Support/opencode";
  darwinSystemConfigPath = "${darwinSystemConfigDir}/opencode.json";
in
{
  config = mkMerge [
    {
      assertions = [{
        assertion = !opencodeActive || opencodeMajor >= 2;
        message = ''
          aiAgents.targets.opencode.enable renders OpenCode's v2 `mcp.servers` layout into
          the system config directory, which OpenCode ${pkgs.opencode.version} (major version ${toString opencodeMajor}) does not read. Update nixpkgs to an OpenCode 2 release or set aiAgents.targets.opencode.enable = false.
        '';
      }];
    }

    (mkIf (opencodeActive && pkgs.stdenv.hostPlatform.isLinux) {
      environment.etc.${linuxSystemConfigPath}.source = systemConfigFile;
    })

    (mkIf pkgs.stdenv.hostPlatform.isDarwin {
      system.activationScripts.postActivation.text =
        if opencodeActive then
          ''
            /bin/mkdir -p "${darwinSystemConfigDir}"
            /bin/ln -sfn "${systemConfigFile}" "${darwinSystemConfigPath}"
          ''
        else
          ''
            /bin/rm -f "${darwinSystemConfigPath}"
          '';
    })
  ];
}
