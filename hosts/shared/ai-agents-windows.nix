{ config, lib, pkgs, ... }:
let
  inherit (lib) mkEnableOption mkOption types;

  aiAgentsLib = import ./ai-agents-lib.nix { inherit lib pkgs; };

  cfg = config.aiAgents.windows;
in
{
  # Host decisions for the native Windows side of a WSL host. The bundle itself is rendered by
  # home/features/ai/windows-bundle.nix (it needs the Home Manager instruction sections) and
  # exposed as a flake package by flake/windows-ai-bundle.nix; modules/windows/ai deploys it on
  # Windows. Only deploy policy (backups, skipped targets) lives in hosts/<host>/windows/ai.
  options.aiAgents.windows = {
    enable = mkEnableOption "the native Windows AI bundle (agent instructions, skills and MCP servers for Claude Code and Codex on the Windows side of this host)" // {
      default = false;
    };

    targets = mkOption {
      type = types.listOf (types.enum aiAgentsLib.windowsClientTargets);
      default = aiAgentsLib.windowsClientTargets;
      description = ''
        Native Windows clients the bundle renders for. A client also disabled in
        aiAgents.targets.<client>.enable is left out.
      '';
    };

    mcpStartupTimeoutSec = mkOption {
      type = types.nullOr types.int;
      default = 60;
      description = ''
        Codex `startup_timeout_sec` for Windows MCP servers that declare none. Their first
        start resolves the npm or PyPI package into the Windows cache, which takes longer than
        Codex's 10-second default. Null keeps Codex's default.
      '';
    };
  };

  config.assertions = [{
    assertion = builtins.all (target: builtins.elem target aiAgentsLib.clientTargets) aiAgentsLib.windowsClientTargets;
    message = "hosts/shared/ai-agents-lib.nix windowsClientTargets must be a subset of clientTargets.";
  }];

  config.warnings = lib.optional (cfg.enable && cfg.targets == [ ])
    "aiAgents.windows.enable is set but aiAgents.windows.targets is empty: the Windows bundle carries no client files.";
}
