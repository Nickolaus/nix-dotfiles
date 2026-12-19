{ config, lib, osConfig ? { }, pkgs, ... }:
let
  inherit (lib) concatMap concatMapStringsSep escapeShellArg filterAttrs mkIf;

  aiCfg = if osConfig ? aiAgents then osConfig.aiAgents else null;

  opencodeEnabled = aiCfg != null && aiCfg.enable && aiCfg.targets.opencode.enable;

  enabledMcpServers =
    if aiCfg != null then
      filterAttrs (_: server: server.enabled && builtins.elem "opencode" server.targets) aiCfg.mcpServers
    else
      { };

  managedServerNames = builtins.attrNames enabledMcpServers;

  # Every environment variable the rendered system config refers to by name. Only
  # bearer-token variables are rendered as `{env:NAME}` (headers): `inheritEnv` names are
  # not rendered for OpenCode, since its local servers inherit the service environment.
  # Derived from the same server definitions hosts/shared/opencode.nix renders, so the
  # status output cannot list a name the config does not reference.
  referencedEnvVars = lib.unique (concatMap
    (server: lib.optional (server.bearerTokenEnvVar != null) server.bearerTokenEnvVar)
    (builtins.attrValues enabledMcpServers));

  # Mirrors the path hosts/shared/opencode.nix writes (opencode.ai/docs/config #locations).
  systemConfigPath =
    if pkgs.stdenv.hostPlatform.isDarwin
    then "/Library/Application Support/opencode/opencode.json"
    else "/etc/opencode/opencode.json";

  opencodeStatus = pkgs.writeShellScriptBin "opencode-status" ''
    set -euo pipefail

    echo "OpenCode: $(opencode --version 2>/dev/null || echo 'not on PATH')"
    echo
    echo "System config (Nix-managed MCP layer, highest precedence): ${systemConfigPath}"
    if [ -f ${escapeShellArg systemConfigPath} ]; then
      echo "  ok      file exists"
    else
      echo "  missing apply the system configuration (nixos-rebuild / darwin-rebuild)"
    fi
    echo
    echo "Managed MCP servers (aiAgents.mcpServers, opencode targets):"
    ${concatMapStringsSep "\n" (name: ''
      echo "  - ${name}"
    '') managedServerNames}
    echo "  A user or project config cannot override or disable these entries; to stop one,"
    echo "  remove \"opencode\" from its aiAgents.mcpServers.<name>.targets (or set"
    echo "  enabled = false) and rebuild."
    echo
    echo "Connection state for the current directory: opencode mcp list"
    echo
    echo "Environment variables referenced by name ({env:NAME}) in that file:"
    ${concatMapStringsSep "\n" (name: ''
      echo "  - ${name}"
    '') (if referencedEnvVars == [ ] then [ "(none)" ] else referencedEnvVars)}
    echo "  OpenCode's v2 background service resolves {env:...} from its own process"
    echo "  environment when it loads the config, not from the shell a command is typed"
    echo "  in. After exporting them (the login shell already does), run"
    echo "  'opencode service restart' from that shell, or persist them with"
    echo "  'opencode service set env NAME value' (opencode.ai/docs/cli/commands)."
    echo
    echo "User config ~/.config/opencode/opencode.json is left alone (yours; also written"
    echo "  by 'opencode mcp add')."
    echo
    echo "Global instructions: the shared ~/.agents/AGENTS.md (agentInstructions.text), linked"
    echo "as ~/.config/opencode/AGENTS.md -- every section the other agents get."
    echo
    echo "Skills: OpenCode scans the ~/.agents/skills/ directory itself -- the same directory"
    echo "Codex, Vibe and pi use -- so the catalog's skills need no separate rendering"
    echo "(agent-catalog-status). It also scans ~/.claude/skills/, so a skill rendered for"
    echo "Claude Code appears there too; the ~/.agents/skills copy is the one that wins."
    echo
    echo "rtk plugin: ~/.config/opencode/plugins/rtk.ts (Nix-managed link, loaded from that"
    echo "directory automatically) -- transparently rewrites bash tool calls through rtk."
    if [ -f "$HOME/.config/opencode/plugins/rtk.ts" ]; then
      echo "  ok      installed"
    else
      echo "  missing not created yet -- apply Home Manager"
    fi
  '';
in
{
  home.packages = mkIf opencodeEnabled [ opencodeStatus ];
}
