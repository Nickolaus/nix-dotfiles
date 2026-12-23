{ config, flake, lib, osConfig ? { }, pkgs, ... }:

# The native Windows AI bundle: the agent instructions, catalog skills and MCP servers of this
# host, rendered for Claude Code and Codex running natively on the Windows side of a WSL host.
#
# Nothing here is written to this host. The bundle is a plain directory of real files (no
# symlinks, no store paths) that flake/windows-ai-bundle.nix exposes as
# `packages.<system>.windows-ai-bundle-<host>`, scripts/windows-apply.sh delivers to Windows
# (and, on a host with windowsSetup.applyOnSwitch, the switch itself:
# home/features/windows/apply-on-switch.nix), and modules/windows/ai deploys there as owned
# files. Layout:
#
#   home/<path>            files and directories deployed under %USERPROFILE%, same layout the
#                          clients read: .claude/CLAUDE.md, .claude/skills/<name>/,
#                          .codex/AGENTS.md, .codex/managed_config.toml, .agents/skills/<name>/
#   claude/mcp/<name>.json one Claude Code MCP server definition each, for `claude mcp add-json`
#   manifest.json          schema version, revisions, and per target the owned roots under
#                          home/, the MCP server names and the programs they need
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
#   every start (https://learn.chatgpt.com/docs/enterprise/managed-configuration). That page
#   files managed_config.toml under the "legacy device-managed" mechanism and points to Agent
#   security Defaults for cloud-managed starting values (checked 2026-12-22). The user's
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
    (_: server: server.enabled && builtins.elem "windows" server.platforms)
    aiCfg.mcpServers;
  serversFor = target: filterAttrs
    (_: server: builtins.elem target server.targets
      # Codex gets its servers through managed_config.toml only.
      && (target != "codex" || aiCfg.codex.managed.enable)
      # The effective value: a per-target override can add a token too.
      && (aiAgentsLib.effectiveServerFor target server).bearerTokenEnvVar == null)
    windowsServers;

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
    ++ lib.optional (target == "codex" && aiCfg.codex.managed.enable) {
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

  repoRev = flake.shortRev or flake.dirtyShortRev or "unknown";

  # Without repoRev: that is added by `bundle` only (see there).
  manifest = {
    schemaVersion = 1;
    host = osConfig.networking.hostName;
    inputs = lib.mapAttrs (_: input: input.shortRev or "unknown") aiSources.skills;
    targets = lib.genAttrs targets (target: {
      roots = map (entry: entry.root) (rootsFor target);
      mcpServers = builtins.attrNames (serversFor target);
      # Programs those servers need on the Windows PATH (health check `ai-mcp-tools`).
      mcpPrograms = lib.unique (map (server: aiAgentsLib.windowsLauncherProgram server.launcher)
        (builtins.filter (server: !(aiAgentsLib.isUrlTransport server))
          (map (aiAgentsLib.effectiveServerFor target) (builtins.attrValues (serversFor target)))));
    });
  };

  claudeMcpFiles = lib.optionalAttrs (hasTarget "claude")
    (lib.mapAttrs (name: server: pkgs.writeText "claude-mcp-${name}.json" (builtins.toJSON (renderClaudeServer name server)))
      (serversFor "claude"));

  # Two derivations, so the revision label does not make every commit a new bundle:
  # - bundleContent: every file, with a manifest.json without `repoRev`. A commit that
  #   changes nothing deployed keeps its store path; an update of the tools that build it does
  #   not, so home/features/windows/apply-on-switch.nix keys its switch-time run on its files.
  # - bundle: a copy of bundleContent whose manifest.json adds `repoRev` (the `ai-bundle-stale`
  #   check compares it with install.json). This is what is delivered to Windows.
  # Both run the scan, so neither can exist unscanned.
  bundleContent = pkgs.runCommand "windows-ai-bundle-content-${osConfig.networking.hostName}" { } (''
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
        cp -rL ${entry.source}/. ${dest}/
      '')
    allRoots
  + lib.concatStringsSep "\n" (lib.mapAttrsToList
    (name: file: ''cp ${file} "$out/claude/mcp/"${lib.escapeShellArg "${name}.json"}'')
    claudeMcpFiles)
  + ''

    chmod -R u+w,a+rX "$out"
  '' + scanScript);

  bundle = pkgs.runCommand "windows-ai-bundle-${osConfig.networking.hostName}" { } (''
    set -euo pipefail
    mkdir -p "$out"
    cp -r ${bundleContent}/. "$out/"
    chmod -R u+w "$out"
    cp ${pkgs.writeText "windows-ai-bundle-manifest.json" (builtins.toJSON (manifest // { inherit repoRev; }))} "$out/manifest.json"
    chmod -R u+w,a+rX "$out"
  '' + scanScript);

  # Part of the bundle derivation itself, so an unscanned bundle cannot exist: neither
  # scripts/windows-apply.sh (which builds and delivers it) nor `nix flake check` (which builds it
  # as checks.<system>.windows-ai-bundle-<host>) can get one past this. The eval-time assertions
  # cover instruction sections and SKILL.md; this covers every file and every path:
  # - fixed strings from aiAgentsLib.windowsDeniedReferences (Linux-only commands, store paths);
  # - shapes of credentials, and runtime-only paths of a Nix host (/run/..., including
  #   sops-nix's /run/user/<uid>/secrets);
  # - symlinks: Windows gets copies, a symlink from a WSL path is meaningless there;
  # - names Windows cannot hold: reserved characters, a trailing dot or space, reserved device
  #   names (with or without an extension), and paths that differ only in case (NTFS folders are
  #   case-insensitive by default)
  #   (https://learn.microsoft.com/en-us/windows/win32/fileio/naming-a-file).
  scanScript = ''

    fail=0
    printf '%s\n' ${lib.escapeShellArgs aiAgentsLib.windowsDeniedReferences} > "$TMPDIR/denied.txt"
    if ${pkgs.gnugrep}/bin/grep -rnF -f "$TMPDIR/denied.txt" "$out"; then
      echo "error: the Windows bundle references Linux-only commands or store paths (above)." >&2
      fail=1
    fi
    if ${pkgs.gnugrep}/bin/grep -rnE \
      -e '\bgh[pousr]_[A-Za-z0-9]{20,}' \
      -e '\bgithub_pat_[A-Za-z0-9_]{20,}' \
      -e '\b(ctx7)?sk-[A-Za-z0-9_-]{20,}' \
      -e '\bAKIA[0-9A-Z]{16}\b' \
      -e '-----BEGIN [A-Z ]*PRIVATE KEY-----' \
      -e '\bxox[abposr]-[A-Za-z0-9-]{10,}' \
      -e '(^|[^A-Za-z0-9_.-])/run/' \
      "$out"; then
      echo "error: the Windows bundle contains a credential-shaped string or a /run/ path (above)." >&2
      fail=1
    fi
    links=$(${pkgs.findutils}/bin/find "$out" -type l)
    if [ -n "$links" ]; then
      echo "error: the Windows bundle contains symlinks: $links" >&2
      fail=1
    fi
    ${pkgs.findutils}/bin/find "$out" -mindepth 1 -printf '%P\n' > "$TMPDIR/paths.txt"
    if LC_ALL=C ${pkgs.gnugrep}/bin/grep -nE \
      -e '[[:cntrl:]:*?"<>|\\]' \
      -e '[. ](/|$)' \
      "$TMPDIR/paths.txt"; then
      echo "error: the Windows bundle has paths Windows cannot hold (reserved character, or a name ending in a dot or space; above)." >&2
      fail=1
    fi
    if LC_ALL=C ${pkgs.gnugrep}/bin/grep -niE '(^|/)(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(\.[^/]*)?(/|$)' "$TMPDIR/paths.txt"; then
      echo "error: the Windows bundle has reserved Windows device names as file or folder names (above)." >&2
      fail=1
    fi
    dups=$(LC_ALL=C ${pkgs.coreutils}/bin/tr '[:upper:]' '[:lower:]' < "$TMPDIR/paths.txt" | LC_ALL=C ${pkgs.coreutils}/bin/sort | ${pkgs.coreutils}/bin/uniq -d)
    if [ -n "$dups" ]; then
      echo "error: the Windows bundle has paths that differ only in case: $dups" >&2
      fail=1
    fi
    if [ "$fail" -ne 0 ]; then
      echo "windows-ai-bundle: scan failed; nothing was delivered." >&2
      exit 1
    fi
  '';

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
      The native Windows AI bundle of this host (see the header of this file), with the
      repository revision in its manifest. Exposed by flake/windows-ai-bundle.nix; part of the
      Home Manager generation only on a host with windowsSetup.applyOnSwitch, whose activation
      step delivers it (home/features/windows/apply-on-switch.nix).
    '';
  };

  options.aiAgentsWindows.bundleContent = mkOption {
    type = types.nullOr types.package;
    internal = true;
    readOnly = true;
    default = if enabled then bundleContent else null;
    defaultText = lib.literalMD "the revision-free bundle content when `aiAgents.windows.enable` is set on the system, else null";
    description = ''
      The same files as aiAgentsWindows.bundle without the repository revision in manifest.json,
      so a commit that changes nothing deployed keeps it. Its files are hashed as a change key;
      never delivered.
    '';
  };

  config.assertions = bundleAssertions;
}
