{ lib, pkgs }:
let
  inherit (lib) concatMap concatStringsSep escapeShellArg escapeShellArgs optionalString;
in
rec {
  # Every agent client configuration is rendered for, in a stable display order.
  # This is the single source of truth for the client enum (hosts/shared/ai-agents.nix
  # `clientType`, `targets` defaults and `targetOverrides` keys), the skill fan-out
  # (`renderedSkillPathsFor`, hosts/shared/ai-agent-catalog.nix and
  # home/features/ai/agent-catalog.nix) and the instruction links below -- adding a client
  # is one entry here plus its renderer, never an edit to each consumer's copy of the list.
  clientTargets = [ "codex" "claude" "cursor" "vibe" "opencode" "pi" ];

  # Human-readable names, for option descriptions, status scripts and generated docs.
  clientLabels = {
    codex = "Codex";
    claude = "Claude Code";
    cursor = "Cursor";
    vibe = "Vibe";
    opencode = "OpenCode";
    pi = "Pi";
  };

  # The command each client is run by, for presence checks such as llm-doctor
  # (home/features/ai/ollama.nix). Cursor's CLI is installed as `agent`
  # (home/features/ai/cursor-agent.nix). hosts/shared/ai-agents.nix asserts that every
  # client has exactly one entry here.
  clientCommands = {
    codex = "codex";
    claude = "claude";
    cursor = "agent";
    vibe = "vibe";
    opencode = "opencode";
    pi = "pi";
  };

  # Every platform a host-neutral item (an MCP server, a catalog skill, an agent instruction
  # section) can be rendered for. `windows` is native Windows -- the bundle
  # home/features/ai/windows-bundle.nix builds for the Windows side of a WSL host -- never WSL
  # itself: a WSL host is `linux`. Items default to all of them; anything that needs a Nix store
  # path, a POSIX launcher script or a Linux-only service narrows its own `platforms`.
  platforms = [ "linux" "darwin" "windows" ];

  # The platform the evaluating host renders its own files for (`windows` is never native here:
  # Nix does not run on Windows, the Windows side is rendered into the bundle instead).
  hostPlatformName = if pkgs.stdenv.hostPlatform.isDarwin then "darwin" else "linux";

  # The clients the native Windows bundle renders for (home/features/ai/windows-bundle.nix).
  # A subset of clientTargets; hosts/shared/ai-agents-windows.nix asserts that.
  windowsClientTargets = [ "claude" "codex" ];

  # Commands and paths that exist only where Nix renders the host itself. Text that reaches
  # native Windows -- instruction sections and catalog skills whose `platforms` include
  # "windows", and every file of the Windows bundle -- must not mention them, because the
  # agent there would be told to run something that does not exist. Checked at eval
  # (agent-instructions.nix, ai-agent-catalog.nix) and again over the built bundle
  # (home/features/ai/windows-bundle.nix), both from this one list. `/nix/store/` also keeps store
  # paths, which change on every rebuild and mean nothing on Windows, out of the bundle.
  windowsDeniedReferences = [
    "ai-receipt-log"
    "ai-receipt-status"
    "hit-gate"
    "rtk gain"
    "codex-ai-status"
    "chonkie-status"
    "crawl4ai-server"
    "graphify-ensure"
    "graphify-onboard"
    "mcp-profile-"
    "headroom_compress"
    "codebase-memory-onboard"
    "/nix/store/"
    "/run/current-system/"
  ];

  # Names from windowsDeniedReferences that occur in `text`, for assertion messages.
  windowsDeniedReferencesIn = text:
    builtins.filter (ref: lib.hasInfix ref text) windowsDeniedReferences;

  # Environment variables Codex must never pass to the commands it runs. Shared by the
  # system-managed Linux/Darwin config (hosts/shared/codex.nix) and the native Windows
  # managed_config.toml (home/features/ai/windows-bundle.nix), so the two cannot drift.
  codexShellEnvExclude = [
    "GH_TOKEN"
    "GITHUB_TOKEN"
    "GITHUB_PERSONAL_ACCESS_TOKEN"
    "CODEX_GITHUB_TOKEN"
  ];

  # Per-client user-level instruction files that link to the one shared
  # ~/.agents/AGENTS.md (home/features/ai/agent-instructions.nix), keyed by client.
  # Cursor is absent on purpose: its User Rules are GUI-only and never reach disk
  # (cursor.com/help/customization/rules). Codex, Vibe, OpenCode and pi are listed
  # because each reads exactly this path as its global context file: Codex
  # `~/.codex/AGENTS.md`, Vibe `~/.vibe/AGENTS.md`, OpenCode
  # `~/.config/opencode/AGENTS.md` (opencode.ai/docs/rules #scope; without it OpenCode
  # falls back to ~/.claude/CLAUDE.md), pi `~/.pi/agent/AGENTS.md` (docs.pi.dev/latest/
  # configuration #agent-directory).
  instructionFiles = {
    codex = ".codex/AGENTS.md";
    claude = ".claude/CLAUDE.md";
    vibe = ".vibe/AGENTS.md";
    opencode = ".config/opencode/AGENTS.md";
    pi = ".pi/agent/AGENTS.md";
  };

  # Package-manager launched MCP/runtime packages must be pinned in one place,
  # not left to `@latest` or floating `uvx` resolution. These are runtime
  # package versions, not Nix package versions: bump them intentionally after
  # validating startup for every consumer rendered from this file.
  mcpPackageVersions = {
    npm = {
      # renovate: datasource=npm depName=@upstash/context7-mcp
      context7 = "4.9.21";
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
      crawl4ai = "0.9.7";
      # renovate: datasource=pypi depName=fastmcp versioning=pep440
      fastmcp = "4.2.12";
      # renovate: datasource=pypi depName=mcp-server-fetch versioning=pep440
      fetch = "2026.12.25";
      # renovate: datasource=pypi depName=headroom-ai versioning=pep440
      headroom = "0.46.0";
      # renovate: datasource=pypi depName=mcp-nixos versioning=pep440
      nixos = "3.2.2";
      # renovate: datasource=pypi depName=pyghidra-mcp versioning=pep440
      pyghidraMcp = "0.3.0";
      # renovate: datasource=pypi depName=mcp-server-time versioning=pep440
      time = "2026.12.25";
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
  #
  # Two optional hooks cover a caller that needs more than the single value file:
  # `extraJqArgs` appends shell-escaped jq arguments after that `--slurpfile` (e.g. a second
  # `--slurpfile` holding a previously-managed-names sidecar), and `afterSuccess` runs
  # after the merged file has replaced the original -- success path only, so a sidecar is
  # never advanced past a merge that was skipped as invalid JSON. Callers that use
  # `extraJqArgs` to slurp a runtime file must make sure that file exists first: jq
  # fails on a missing --slurpfile, and a jq failure aborts the activation script (Home
  # Manager runs it under `set -e`) rather than risk `mv`-ing a truncated file into place.
  mkJsonMergeActivation =
    { configPath
    , defaultContent ? "{}"
    , jqArgName
    , jqFilter
    , valueFile
    , invalidJsonWarning
    , extraJqArgs ? [ ]
    , afterSuccess ? ""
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
          ${escapeShellArgs extraJqArgs} \
          ${escapeShellArg jqFilter} \
          "$config_file" > "$tmp_file"
        mv "$tmp_file" "$config_file"
        ${afterSuccess}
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

  # Both package-manager launchers return the store-pinned `command`/`args` every Linux and
  # Darwin renderer uses, plus `launcher`: the same recipe without the store path, which
  # windowsStdioCommand below turns into a command native Windows can run from PATH. One
  # call site, two renderings, so the pinned package version cannot differ between them.
  mkNpxCommand =
    { package
    , version
    , args ? [ ]
    }:
    {
      command = "${pkgs.nodejs}/bin/npx";
      args = [ "-y" "${package}@${version}" ] ++ args;
      launcher = {
        kind = "npx";
        inherit package version args;
      };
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
      args = uvxArgs { inherit packageSpec executable withPackages args; };
      launcher = {
        kind = "uvx";
        inherit package version executable extras withPackages args;
      };
    };

  uvxArgs = { packageSpec, executable, withPackages, args }:
    [ "--from" packageSpec ]
    ++ concatMap (dependency: [ "--with" dependency ]) withPackages
    ++ [ executable ]
    ++ args;

  # The native Windows command for a stdio server's `launcher` (see mkNpxCommand). npx is a
  # `.cmd` shim on Windows, which a client spawning the command without a shell cannot
  # execute, so it goes through `cmd /c`; uvx is a real `.exe` (scoop shim) and runs as is.
  # Both resolve from the Windows user's PATH, never from the Nix store.
  windowsStdioCommand = launcher:
    if launcher.kind == "npx" then
      {
        command = "cmd";
        args = [ "/c" "npx" "-y" "${launcher.package}@${launcher.version}" ] ++ launcher.args;
      }
    else if launcher.kind == "uvx" then
      {
        command = "uvx";
        args = uvxArgs {
          packageSpec = mkUvxPackageSpec { inherit (launcher) package version extras; };
          inherit (launcher) executable withPackages args;
        };
      }
    else
      {
        command = launcher.executable;
        inherit (launcher) args;
      };

  # The program windowsStdioCommand needs on the Windows PATH, for the `ai-mcp-tools` health
  # check (modules/windows/ai). Not its `command`: for npx that is always `cmd`.
  windowsLauncherProgram = launcher:
    if launcher.kind == "exe" then launcher.executable else launcher.kind;

  # Per-client user-level skill directory. `codex`, `vibe`, `opencode` and `pi` all
  # implement the Agent Skills spec and read `~/.agents/skills/` directly, so they share
  # one rendered copy instead of a per-client duplicate:
  #   - OpenCode: "Global compatibility: ~/.claude/skills, ~/.agents/skills"
  #     (opencode.ai/docs/skills #discovery).
  #   - pi: "Pi also supports the Agent Skills locations ~/.agents/skills/"
  #     (its bundled docs/skills.md).
  # OpenCode and pi additionally scan their own and the Claude directory, so rendering a
  # skill to more than one of those would only create same-ID duplicates: pi keeps the
  # first-discovered copy and warns, and OpenCode makes the later source win.
  skillTargetDir = target: {
    codex = ".agents/skills";
    claude = ".claude/skills";
    cursor = ".cursor/skills";
    vibe = ".agents/skills";
    opencode = ".agents/skills";
    pi = ".agents/skills";
  }.${target};

  skillTargetPath = target: name: "${skillTargetDir target}/${name}";

  renderedSkillPathsFor = enabledTargets: name: skill:
    lib.unique (map (target: skillTargetPath target name) (
      builtins.filter
        (target: builtins.elem target enabledTargets && builtins.elem target skill.targets)
        clientTargets
    ));
}
