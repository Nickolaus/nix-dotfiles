{ lib, pkgs }:
let
  inherit (lib) concatMap concatStringsSep escapeShellArg optionalString;
in
rec {
  # Package-manager launched MCP/runtime packages must be pinned in one place,
  # not left to `@latest` or floating `uvx` resolution. These are runtime
  # package versions, not Nix package versions: bump them intentionally after
  # validating startup for every consumer rendered from this file.
  mcpPackageVersions = {
    npm = {
      # renovate: datasource=npm depName=@upstash/context7-mcp
      context7 = "4.9.15";
      # renovate: datasource=npm depName=chrome-devtools-mcp
      chromeDevtools = "1.17.0";
      # renovate: datasource=npm depName=puppeteer-mcp-server
      puppeteer = "0.7.2";
      # renovate: datasource=npm depName=@modelcontextprotocol/server-memory
      memory = "2.2.4";
      # renovate: datasource=npm depName=@modelcontextprotocol/server-sequential-thinking
      sequentialThinking = "2.2.2";
    };
    pypi = {
      # renovate: datasource=pypi depName=crawl4ai versioning=pep440
      crawl4ai = "0.9.6";
      # renovate: datasource=pypi depName=mcp-server-fetch versioning=pep440
      fetch = "2026.12.18";
      # renovate: datasource=pypi depName=headroom-ai versioning=pep440
      headroom = "0.46.0";
      # renovate: datasource=pypi depName=mcp-nixos versioning=pep440
      nixos = "3.1.2";
      # renovate: datasource=pypi depName=pyghidra-mcp versioning=pep440
      pyghidraMcp = "0.3.0";
      # renovate: datasource=pypi depName=mcp-server-time versioning=pep440
      time = "2026.12.18";
    };
  };

  # nixpkgs' ghidra is the backing install pyghidra-mcp drives, and it is not
  # available on every platform this repo is evaluated for. Gate the MCP server
  # entry and the ghidra feature module on the same predicate so an unsupported
  # host renders neither instead of failing to evaluate. Only read
  # `pkgs.ghidra`'s store path inside a branch guarded by this.
  ghidraSupported = lib.meta.availableOn pkgs.stdenv.hostPlatform pkgs.ghidra;

  # Shared by every script that reads/edits TOML via tomlkit (Vibe's config.toml merge,
  # the MCP-profile onboarding scripts) -- one derivation instead of each caller declaring
  # its own identical `pkgs.python3.withPackages (ps: [ ps.tomlkit ])`.
  tomlkitPython = pkgs.python3.withPackages (ps: [ ps.tomlkit ]);

  # Shared by every activation script that owns exactly one top-level key in a JSON config
  # file a third-party tool also writes to (Claude's `.claude.json` mcpServers) --
  # create-if-missing, validate, `jq --slurpfile` merge, atomic `mv`, parameterized by the
  # one jq filter the caller needs. Not used for TOML mergers (Codex/Vibe): those need
  # genuinely different control flow (delete-only vs. full merge with a state sidecar), not
  # just a different filter string, so forcing them through this same shape would add
  # coupling instead of removing duplication.
  mkJsonMergeActivation =
    { configPath
    , defaultContent ? "{}"
    , jqArgName
    , jqFilter
    , valueFile
    , invalidJsonWarning
    }:
    ''
      config_file=${escapeShellArg configPath}
      mkdir -p "$(dirname "$config_file")"
      if [ ! -f "$config_file" ]; then
        echo ${escapeShellArg defaultContent} > "$config_file"
      fi
      if ${pkgs.jq}/bin/jq empty "$config_file" >/dev/null 2>&1; then
        tmp_file="$(mktemp)"
        ${pkgs.jq}/bin/jq --slurpfile ${jqArgName} ${escapeShellArg valueFile} \
          ${escapeShellArg jqFilter} \
          "$config_file" > "$tmp_file"
        mv "$tmp_file" "$config_file"
      else
        echo ${escapeShellArg invalidJsonWarning} >&2
      fi
    '';

  # The disable-direction counterpart to mkJsonMergeActivation, for the opposite case:
  # a JSON file holds an *array* some other tool (or this repo's own opt-in installers)
  # also appends entries to, and disabling one Nix-managed feature should remove exactly
  # the one entry it owns, leaving everything else in the array untouched -- e.g. rtk's
  # Claude/Cursor hook entries in `hooks.PreToolUse`/`hooks.preToolUse`. Genuinely reused
  # (not a forced abstraction): both callers have identical mechanics -- filter the array
  # at `arrayPath`, keep entries matching `predicate`, no-op gracefully if the file is
  # missing or invalid -- differing only in the path and the one predicate expression.
  mkJsonArrayEntryRemoval =
    { configPath
    , arrayPath
    , predicate
    , invalidJsonWarning ? "warning: ${configPath} is not valid JSON; skipping entry removal"
    }:
    ''
      config_file=${escapeShellArg configPath}
      if [ -f "$config_file" ]; then
        if ${pkgs.jq}/bin/jq empty "$config_file" >/dev/null 2>&1; then
          tmp_file="$(mktemp)"
          ${pkgs.jq}/bin/jq \
            '${arrayPath} = ((${arrayPath} // []) | map(select(${predicate})))' \
            "$config_file" > "$tmp_file"
          mv "$tmp_file" "$config_file"
        else
          echo ${escapeShellArg invalidJsonWarning} >&2
        fi
      fi
    '';

  effectiveServerFor = target: server:
    let
      override = server.targetOverrides.${target};
    in
    server // {
      type = if override.type != null then override.type else server.type;
      url = if override.url != null then override.url else server.url;
      command = if override.command != null then override.command else server.command;
      args = if override.args != null then override.args else server.args;
      env = server.env // override.env;
      isolateWorkingDirectory =
        if override.isolateWorkingDirectory != null then override.isolateWorkingDirectory else server.isolateWorkingDirectory;
      workingDirectory =
        if override.workingDirectory != null then override.workingDirectory else server.workingDirectory;
      headers = server.headers // override.headers;
      bearerTokenEnvVar =
        if override.bearerTokenEnvVar != null then override.bearerTokenEnvVar else server.bearerTokenEnvVar;
      inheritEnv = if override.inheritEnv != null then override.inheritEnv else server.inheritEnv;
      startupTimeoutSec =
        if override.startupTimeoutSec != null then override.startupTimeoutSec else server.startupTimeoutSec;
    };

  isUrlTransport = server: server.type == "http" || server.type == "sse";

  isolatedStdioLauncher = name: server:
    pkgs.writeShellScript "ai-agent-mcp-${name}" (
      ''
        set -eu

        if [ -n "''${AI_AGENTS_MCP_STATE_DIR:-}" ]; then
          state_root="$AI_AGENTS_MCP_STATE_DIR"
        else
          if [ -z "''${HOME:-}" ]; then
            echo "HOME must be set to derive the MCP state directory" >&2
            exit 1
          fi

          case "$(${pkgs.coreutils}/bin/uname -s 2>/dev/null || uname -s)" in
            Darwin)
              state_root="$HOME/Library/Logs/ai-agents/mcp"
              ;;
            *)
              state_root="''${XDG_STATE_HOME:-$HOME/.local/state}/ai-agents/mcp"
              ;;
          esac
        fi

        server_name=${escapeShellArg name}
      '' + (
        if server.workingDirectory != null then
          ''
            run_dir=${escapeShellArg server.workingDirectory}
          ''
        else
          ''
            run_dir="$state_root/$server_name"
          ''
      ) + ''

        ${pkgs.coreutils}/bin/mkdir -p "$run_dir"
        cd "$run_dir"
        exec ${escapeShellArg server.command} "$@"
      ''
    );

  renderStdioCommand = name: server:
    let
      useIsolatedWorkingDirectory = server.isolateWorkingDirectory || server.workingDirectory != null;
    in
    {
      command =
        if useIsolatedWorkingDirectory then
          "${isolatedStdioLauncher name server}"
        else
          server.command;
    };

  mkNpxCommand =
    { package
    , version
    , args ? [ ]
    }:
    {
      command = "${pkgs.nodejs}/bin/npx";
      args = [ "-y" "${package}@${version}" ] ++ args;
    };

  mkUvxPackageSpec =
    { package
    , version
    , extras ? [ ]
    }:
    "${package}${optionalString (extras != [ ]) "[${concatStringsSep "," extras}]"}==${version}";

  mkUvxCommand =
    { package
    , version
    , executable ? package
    , extras ? [ ]
    , withPackages ? [ ]
    , args ? [ ]
    }:
    let
      packageSpec = mkUvxPackageSpec { inherit package version extras; };
    in
    {
      command = "${pkgs.uv}/bin/uvx";
      args =
        [ "--from" packageSpec ]
        ++ concatMap (dependency: [ "--with" dependency ]) withPackages
        ++ [ executable ]
        ++ args;
    };

  # Claude Code config directories (aiAgents.targets.claude.configDirs), or
  # the default one when the system config does not define aiAgents.
  claudeConfigDirsFor = aiCfg:
    if aiCfg != null then aiCfg.targets.claude.configDirs else [ ".claude" ];

  # Claude Code keeps `.claude.json` in $HOME for the default `.claude`
  # directory and inside the directory for any other `CLAUDE_CONFIG_DIR`.
  claudeJsonPath = home: dir:
    if dir == ".claude" then "${home}/.claude.json" else "${home}/${dir}/.claude.json";

  # Shell lines that point Claude Code at one config directory: the default
  # directory must run with CLAUDE_CONFIG_DIR unset, or Claude Code would
  # look for `.claude.json` inside it.
  claudeConfigDirEnv = dir:
    if dir == ".claude" then "unset CLAUDE_CONFIG_DIR"
    else ''export CLAUDE_CONFIG_DIR="$HOME/${dir}"'';

  # Wrapper command for a non-default directory: `.claude-personal` gives
  # `claude-personal`.
  claudeWrapperName = dir: lib.removePrefix "." dir;

  skillTargetDirs = claudeConfigDirs: target: {
    codex = [ ".agents/skills" ];
    claude = map (dir: "${dir}/skills") claudeConfigDirs;
    cursor = [ ".cursor/skills" ];
    vibe = [ ".agents/skills" ];
  }.${target};

  renderedSkillPathsFor = claudeConfigDirs: enabledTargets: name: skill:
    lib.unique (concatMap (target: map (dir: "${dir}/${name}") (skillTargetDirs claudeConfigDirs target)) (
      builtins.filter
        (target: builtins.elem target enabledTargets && builtins.elem target skill.targets)
        [ "codex" "claude" "cursor" "vibe" ]
    ));
}
