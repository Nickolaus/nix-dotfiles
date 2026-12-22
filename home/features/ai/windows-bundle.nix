{ config, flake, lib, osConfig ? { }, pkgs, ... }:

# The native Windows AI bundle: the agent instructions, catalog skills and MCP servers of this
# host, rendered for Claude Code and Codex running natively on the Windows side of a WSL host.
#
# Nothing here is written to this host. The bundle is a plain directory of real files (no
# symlinks, no store paths) that flake/windows-ai-bundle.nix exposes as
# `packages.<system>.windows-ai-bundle-<host>`, scripts/windows-apply.sh delivers to Windows,
# and modules/windows/ai deploys there as owned files. Layout:
#
#   home/<path>            files and directories deployed under %USERPROFILE%, same layout the
#                          clients read: .claude/CLAUDE.md, .claude/skills/<name>/,
#                          .codex/AGENTS.md, .codex/managed_config.toml, .agents/skills/<name>/
#   claude/mcp/<name>.json one Claude Code MCP server definition each, for `claude mcp add-json`
#   manifest.json          schema version, revisions, and per target the owned roots under
#                          home/ and the MCP server names
#
# Per-client facts the layout rests on (DOC-9):
# - Claude Code reads ~/.claude/CLAUDE.md and personal skills from ~/.claude/skills/<name>/,
#   where `~` is %USERPROFILE% on Windows (https://code.claude.com/docs/en/settings,
#   https://code.claude.com/docs/en/skills).
# - Codex reads the global AGENTS.md from CODEX_HOME (~/.codex) and stops adding instruction
#   files once their combined size reaches project_doc_max_bytes, 32 KiB by default
#   (https://learn.chatgpt.com/docs/agent-configuration/agents-md); user skills from
#   $HOME/.agents/skills (https://learn.chatgpt.com/docs/build-skills); and managed defaults
#   from ~/.codex/managed_config.toml on Windows, layered over the user's own config.toml at
#   every start (https://learn.chatgpt.com/docs/enterprise/managed-configuration). The user's
#   config.toml stays the user's (OWN-1); managed_config.toml is a file Codex only reads.
let
  inherit (lib) filterAttrs mkOption optionalAttrs types;

  aiAgentsLib = import ../../../hosts/shared/ai-agents-lib.nix { inherit lib pkgs; };
  aiSources = import ../../../flake/ai-agent-sources.nix { inherit flake; };
  tomlFormat = pkgs.formats.toml { };

  aiCfg = if osConfig ? aiAgents then osConfig.aiAgents else null;
  winCfg = aiCfg.windows;
  enabled = aiCfg != null && aiCfg.enable && winCfg.enable;
  targets = builtins.filter (target: aiCfg.targets.${target}.enable) winCfg.targets;
  hasTarget = target: builtins.elem target targets;

  instructions = config.agentInstructions.windowsText;

  # A server that authenticates with a bearer token stays out: on the Nix side the token
  # (GITHUB_MCP_TOKEN) is exported into the login session by home/features/secrets/default.nix,
  # and native Windows has no equivalent yet. Rendering it anyway would register a server that
  # fails its handshake in every session (PLAT-1).
  windowsServers = filterAttrs
    (_: server: server.enabled && builtins.elem "windows" server.platforms && server.bearerTokenEnvVar == null)
    aiCfg.mcpServers;
  serversFor = target: filterAttrs (_: server: builtins.elem target server.targets) windowsServers;

  # The stdio command comes from `launcher` only; ai-agents.nix asserts every Windows-eligible
  # stdio server has one and no per-target command/args override.
  renderServerBody = server:
    if aiAgentsLib.isUrlTransport server then
      { url = server.url; }
    else
      aiAgentsLib.windowsStdioCommand server.launcher
      // optionalAttrs (server.env != { }) { env = server.env; };

  renderCodexServer = _name: rawServer:
    let
      server = aiAgentsLib.effectiveServerFor "codex" rawServer;
      timeout = if server.startupTimeoutSec != null then server.startupTimeoutSec else winCfg.mcpStartupTimeoutSec;
    in
    renderServerBody server
    // optionalAttrs (aiAgentsLib.isUrlTransport server && server.headers != { }) { http_headers = server.headers; }
    // optionalAttrs (timeout != null) { startup_timeout_sec = timeout; };

  renderClaudeServer = _name: rawServer:
    let
      server = aiAgentsLib.effectiveServerFor "claude" rawServer;
    in
    { type = if aiAgentsLib.isUrlTransport server then server.type else "stdio"; }
    // renderServerBody server
    // optionalAttrs (aiAgentsLib.isUrlTransport server && server.headers != { }) { inherit (server) headers; };

  # The system-managed Codex config of a Nix host (hosts/shared/codex.nix) without
  # `openai_base_url`: the Headroom proxy it points at runs inside WSL only, so native Codex
  # talks to OpenAI directly.
  codexManagedConfig = {
    commit_attribution = "";
    shell_environment_policy.exclude = aiAgentsLib.codexShellEnvExclude;
    mcp_servers = lib.mapAttrs renderCodexServer (serversFor "codex");
  };

  catalogSkills = if aiCfg.catalog.enable then aiCfg.catalog.skills else { };
  skillsFor = target: filterAttrs
    (_: skill: skill.managed && builtins.elem "windows" skill.platforms && builtins.elem target skill.targets)
    catalogSkills;

  # A generated (`text`) skill as a directory, the same files Home Manager renders for it.
  textSkillDir = name: skill: pkgs.runCommand "windows-skill-${name}" { } (''
    mkdir -p "$out"
    cp ${pkgs.writeText "${name}-SKILL.md" skill.text} "$out/SKILL.md"
  '' + lib.concatMapStringsSep "\n"
    (relPath: ''
      mkdir -p "$out/$(dirname ${lib.escapeShellArg relPath})"
      cp ${pkgs.writeText "${name}-${baseNameOf relPath}" skill.extraFiles.${relPath}} "$out"/${lib.escapeShellArg relPath}
    '')
    (builtins.attrNames skill.extraFiles));

  skillSource = name: skill: if skill.source != null then skill.source else textSkillDir name skill;

  instructionsFile = pkgs.writeText "AGENTS.md" instructions;
  codexManagedConfigFile = tomlFormat.generate "codex-managed_config.toml" codexManagedConfig;

  # Every owned root under home/, per target: { root; source; kind }. Each root is one unit of
  # ownership on Windows -- deployed, compared, pruned and backed up as a whole.
  rootsFor = target:
    lib.optional (instructions != "") {
      root = aiAgentsLib.instructionFiles.${target};
      source = instructionsFile;
      kind = "file";
    }
    ++ lib.optional (target == "codex") {
      root = ".codex/managed_config.toml";
      source = codexManagedConfigFile;
      kind = "file";
    }
    ++ lib.mapAttrsToList
      (name: skill: {
        root = aiAgentsLib.skillTargetPath target name;
        source = skillSource name skill;
        kind = "dir";
      })
      (skillsFor target);

  allRoots = lib.concatMap rootsFor targets;
  rootPaths = map (entry: entry.root) allRoots;

  manifest = {
    schemaVersion = 1;
    host = osConfig.networking.hostName;
    repoRev = flake.shortRev or flake.dirtyShortRev or "unknown";
    inputs = lib.mapAttrs (_: input: input.shortRev or "unknown") aiSources.skills;
    targets = lib.genAttrs targets (target: {
      roots = map (entry: entry.root) (rootsFor target);
      mcpServers = builtins.attrNames (serversFor target);
    });
  };

  claudeMcpFiles = lib.optionalAttrs (hasTarget "claude")
    (lib.mapAttrs (name: server: pkgs.writeText "claude-mcp-${name}.json" (builtins.toJSON (renderClaudeServer name server)))
      (serversFor "claude"));

  bundle = pkgs.runCommand "windows-ai-bundle-${osConfig.networking.hostName}" { } (''
    set -euo pipefail
    mkdir -p "$out/home" "$out/claude/mcp"
    cp ${pkgs.writeText "windows-ai-bundle-manifest.json" (builtins.toJSON manifest)} "$out/manifest.json"
  '' + lib.concatMapStringsSep "\n"
    (entry:
      let dest = "$out/home/${lib.escapeShellArg entry.root}";
      in
      if entry.kind == "file" then ''
        mkdir -p "$(dirname ${dest})"
        cp -L ${entry.source} ${dest}
      '' else ''
        mkdir -p ${dest}
        cp -rL --no-preserve=mode ${entry.source}/. ${dest}/
      '')
    allRoots
  + lib.concatStringsSep "\n" (lib.mapAttrsToList
    (name: file: ''cp ${file} "$out/claude/mcp/"${lib.escapeShellArg "${name}.json"}'')
    claudeMcpFiles)
  + ''

    # Windows gets copies, never links: a symlink from a WSL path is meaningless there.
    links=$(find "$out" -type l)
    if [ -n "$links" ]; then
      echo "windows-ai-bundle: symlinks left in the bundle:" >&2
      echo "$links" >&2
      exit 1
    fi
    chmod -R u+w,a+rX "$out"
  '');

  bundleAssertions = lib.optionals enabled [
    {
      # Codex stops reading instruction files at project_doc_max_bytes (32 KiB by default), and
      # the global file is read first, so a larger one would be cut mid-section silently.
      assertion = !(hasTarget "codex") || builtins.stringLength instructions <= 32768;
      message = "agentInstructions.windowsText is ${toString (builtins.stringLength instructions)} bytes; Codex reads at most 32768 (project_doc_max_bytes). Narrow agentInstructions.sections.<name>.platforms or shorten a section.";
    }
    {
      assertion = lib.unique rootPaths == rootPaths;
      message = "The Windows bundle renders the same path twice: "
        + lib.concatStringsSep ", " (lib.unique (builtins.filter (p: lib.count (q: q == p) rootPaths > 1) rootPaths));
    }
  ];
in
{
  options.aiAgentsWindows.bundle = mkOption {
    type = types.nullOr types.package;
    internal = true;
    readOnly = true;
    default = if enabled then bundle else null;
    defaultText = lib.literalMD "the bundle derivation when `aiAgents.windows.enable` is set on the system, else null";
    description = ''
      The native Windows AI bundle of this host (see the header of this file). Exposed by
      flake/windows-ai-bundle.nix; never part of the Home Manager generation itself.
    '';
  };

  config.assertions = bundleAssertions;
}
