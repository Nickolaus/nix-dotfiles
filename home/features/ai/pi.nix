{ config, lib, osConfig ? { }, pkgs, ... }:
let
  inherit (lib) escapeShellArg filterAttrs mkIf optionalAttrs;

  aiAgentsLib = import ../../../hosts/shared/ai-agents-lib.nix { inherit lib pkgs; };

  aiCfg = if osConfig ? aiAgents then osConfig.aiAgents else null;

  piEnabled = aiCfg != null && aiCfg.enable && aiCfg.targets.pi.enable;

  enabledMcpServers =
    if aiCfg != null then
      filterAttrs (_: server: server.enabled && builtins.elem "pi" server.targets) aiCfg.mcpServers
    else
      { };

  # pi's user-level servers live in `~/.pi/agent/mcp.json` as
  # `{"mcpServers": {<name>: {...}}}`, per the schema pi ships with itself
  # (pi-coding-agent `schemas/mcp.schema.json`; field semantics in its `docs/mcp.md`).
  # Mapping, and what is deliberately *not* mapped:
  #   - No `type` field: a `command` selects stdio and a `url` selects streamable HTTP.
  #   - `startupTimeoutSec` is not rendered. pi's `timeout` is a *per-request* timeout in
  #     seconds (default 60, reset by progress notifications), not a startup budget, so
  #     mapping one onto the other would silently cap slow tool calls such as LSP queries.
  #   - `sse` never reaches this renderer: hosts/shared/ai-agents.nix asserts against it,
  #     because pi rejects the legacy SSE transport outright.
  #   - `inheritEnv` names are not rendered. pi adds `env` on top of the environment the
  #     server inherits, so an inherited variable arrives by itself, while an explicit
  #     `${NAME}` reference to a variable that is unset makes pi fail that server
  #     outright ("Failed to resolve MCP server ... env ... from environment variable",
  #     observed with pi 1.10.0) -- wrong for optional keys such as CONTEXT7_API_KEY.
  #     Same mapping Claude Code gets (home/features/ai/agent-configs.nix).
  #   - `bearerTokenEnvVar` becomes a literal `Authorization` header using pi's `${NAME}`
  #     syntax (allowed in header values), which is also how
  #     `pi mcp add --bearer-token-env-var` records it. With an Authorization header
  #     configured, pi does not attempt OAuth for that server.
  renderPiMcpServer = name: rawServer:
    let
      server = aiAgentsLib.effectiveServerFor "pi" rawServer;
    in
    if aiAgentsLib.isUrlTransport server then
      { url = server.url; }
      // optionalAttrs (server.headers != { } || server.bearerTokenEnvVar != null) {
        headers = server.headers // optionalAttrs (server.bearerTokenEnvVar != null) {
          Authorization = "Bearer \${${server.bearerTokenEnvVar}}";
        };
      }
    else
      {
        command = (aiAgentsLib.renderStdioCommand name server).command;
      }
      // optionalAttrs (server.args != [ ]) { args = server.args; }
      // optionalAttrs (server.env != { }) {
        env = server.env;
      };

  managedServersJson = pkgs.writeText "pi-managed-mcp-servers.json" (builtins.toJSON {
    mcpServers = lib.mapAttrs renderPiMcpServer enabledMcpServers;
  });
  managedServerNames = builtins.attrNames enabledMcpServers;

  agentDir = "${config.home.homeDirectory}/.pi/agent";
  mcpFile = "${agentDir}/mcp.json";
  # Records which names the previous switch wrote, so the next switch can tell a server
  # Nix used to manage (narrowed out of `targets`) from one the user added themselves --
  # both are simply "present and not declared" once the declaration is gone. Same
  # reasoning as vibe.nix's `.nix-managed-mcp-servers.json`.
  stateFile = "${agentDir}/.nix-managed-mcp-servers.json";

  # `~/.pi/agent/mcp.json` is co-owned: pi writes it too (`/mcp` saves `enabled` and
  # exposure changes "to the file that defines the server without replacing unrelated
  # content", docs/mcp.md), and `pi mcp add` appends the user's own servers. So it cannot
  # be a `home.file` link; the activation merge below replaces exactly the Nix-managed
  # entries and leaves the rest of the file alone. Within a managed entry pi's own
  # runtime state (`enabled`, `exposure`, `toolExposure`) is carried over from the
  # existing entry: Nix owns how a server is reached (command/args/env/url/headers), pi
  # owns whether and how the model sees it -- so disabling a managed server in `/mcp`
  # survives a rebuild, while the connection definition itself is re-asserted.
  mergePiMcp =
    let
      merge = aiAgentsLib.mkJsonMergeActivation {
        configPath = mcpFile;
        defaultContent = ''{"$schema": "https://pi.dev/schemas/mcp.schema.json", "mcpServers": {}}'';
        jqArgName = "generated";
        valueFile = "${managedServersJson}";
        extraJqArgs = [ "--slurpfile" "state" stateFile ];
        jqFilter = ''
          ($generated[0].mcpServers) as $managed
          | ($state[0]) as $previouslyManaged
          | .mcpServers as $existing
          | .mcpServers = (
              ($existing // {})
              | with_entries(select(
                  ((.key | IN($managed | keys | .[])) or (.key | IN($previouslyManaged[]))) | not
                ))
            ) + ($managed | with_entries(
                .value += ($existing[.key] // {} | with_entries(select(
                    (.key == "enabled" or .key == "exposure" or .key == "toolExposure") and .value != null
                  )))
              ))
        '';
        # Only advances the sidecar after the merged file replaced the original: a run
        # that skipped as invalid JSON must not make a name look "previously managed".
        afterSuccess = ''
          printf '%s\n' ${escapeShellArg (builtins.toJSON managedServerNames)} > "$state_file"
        '';
        invalidJsonWarning = "warning: ${mcpFile} is not valid JSON; skipping aiAgents MCP merge for pi";
      };
    in
    ''
      pi_dir=${escapeShellArg agentDir}
      state_file=${escapeShellArg stateFile}
      mkdir -p "$pi_dir"
      # jq fails on a missing --slurpfile, and the merge helper lets that failure abort
      # activation rather than risk moving a truncated file into place -- so seed the
      # sidecar before the merge runs.
      if [ ! -f "$state_file" ]; then
        printf '[]\n' > "$state_file"
      fi
      ${merge}
    '';

  piStatus = pkgs.writeShellScriptBin "pi-status" ''
    set -euo pipefail

    echo "pi agent dir: ${agentDir}"
    if [ -f ${escapeShellArg mcpFile} ]; then
      echo "  ok      ${mcpFile}"
    else
      echo "  missing ${mcpFile} -- apply Home Manager, or run 'pi' once"
    fi
    echo
    echo "Managed MCP servers (merged declaratively from aiAgents.mcpServers, pi targets):"
    ${lib.concatMapStringsSep "\n" (name: ''
      echo "  - ${name}"
    '') managedServerNames}
    echo "  Nix owns how each one is reached; pi owns enabled/exposure/toolExposure on them"
    echo "  (changed in '/mcp', carried over by the merge). To stop one, remove \"pi\" from"
    echo "  its aiAgents.mcpServers.<name>.targets and rebuild -- a rebuild then removes it."
    echo "  Anything you added yourself ('pi mcp add') is left alone."
    echo
    echo "Connection state (live): pi mcp list      Logs: ~/.pi/agent/mcp.log"
    echo
    echo "Skills: pi reads ~/.agents/skills/ directly -- the same directory Codex, Vibe and"
    echo "OpenCode use -- so the catalog's skills are already available, with no extra"
    echo "rendering (agent-catalog-status). Project .pi/skills/ and .agents/skills/ are"
    echo "picked up in trusted projects."
    echo
    echo "Instructions: ~/.pi/agent/AGENTS.md links to the shared ~/.agents/AGENTS.md"
    echo "(agentInstructions.text)."
    echo
    echo "rtk extension: ~/.pi/agent/extensions/rtk.ts (rtk's own first-party Pi extension,"
    echo "loaded from that directory automatically) -- transparently rewrites bash tool"
    echo "calls through rtk."
    if [ -f "$HOME/.pi/agent/extensions/rtk.ts" ]; then
      echo "  ok      installed"
    else
      echo "  missing not created yet -- apply Home Manager"
    fi
  '';
in
{
  home.activation.mergePiMcpServers = mkIf piEnabled (
    lib.hm.dag.entryAfter [ "writeBoundary" ] mergePiMcp
  );

  home.packages = mkIf piEnabled [ piStatus ];
}
