{ config, lib, pkgs, ... }:
let
  inherit (lib)
    mkAliasOptionModule
    mkEnableOption
    mkOption
    types
    ;

  aiAgentsLib = import ./ai-agents-lib.nix { inherit lib pkgs; };

  # The client list itself lives in ai-agents-lib.nix (`clientTargets`) so this enum, the
  # `targets` defaults, the `targetOverrides` keys and every home-manager consumer are
  # derived from one definition.
  clientType = types.enum aiAgentsLib.clientTargets;

  transportType = types.enum [ "http" "sse" "stdio" ];

  mcpPackageVersions = aiAgentsLib.mcpPackageVersions;

  mkNpxMcpServer = args:
    {
      type = "stdio";
    } // aiAgentsLib.mkNpxCommand args;

  mkUvxMcpServer = args:
    {
      type = "stdio";
    } // aiAgentsLib.mkUvxCommand args;

  # codebase-memory-mcp's own cache is one shared global DB by default
  # (upstream intentionally cross-repo, see
  # docs/codebase-memory-mcp-scoped-cache-handoff.md). This wrapper stands in
  # for the proposed upstream `CBM_CACHE_SCOPE=git-root` env var: it resolves
  # the git root of its own working directory (inherited from whichever
  # client -- Codex/Claude/Vibe -- spawned it, i.e. the project the session
  # was started in) and points CBM_CACHE_DIR at a per-repo slot under
  # ~/.cache/codebase-memory-mcp/repos/, so every repo gets an isolated cache
  # automatically. Deliberately fails closed (refuses to start) outside a git
  # repo instead of silently falling back to the shared global cache -- same
  # fail-closed contract the upstream ask specifies. This lets the server be
  # natively registered once, globally, like any other MCP server here: no
  # per-repo onboarding, no writing into a repo's own (possibly tracked and
  # shippable) .codex/config.toml, no tracked/untracked file ever touched
  # inside a repo -- the exact rebase/branch-switch corruption documented in
  # docs/codex-mcp-config-rebase-research-2026.md is structurally impossible
  # here because nothing is ever written inside the repo's working tree.
  codebaseMemoryScopedWrapper = pkgs.writeShellScript "codebase-memory-mcp-scoped" ''
    set -euo pipefail

    cbm_bin="/run/current-system/sw/bin/codebase-memory-mcp"

    root="$(${pkgs.git}/bin/git rev-parse --show-toplevel 2>/dev/null)" || {
      echo "codebase-memory-mcp: $PWD is not inside a git repo; refusing to fall back to the shared global cache." >&2
      exit 1
    }

    slug="$(${pkgs.coreutils}/bin/basename "$root" | ${pkgs.coreutils}/bin/tr -c 'A-Za-z0-9_-' '-')"
    hash="$(printf '%s' "$root" | ${pkgs.coreutils}/bin/sha256sum | ${pkgs.coreutils}/bin/cut -c1-12)"
    cache_dir="''${XDG_CACHE_HOME:-$HOME/.cache}/codebase-memory-mcp/repos/$slug-$hash"
    ${pkgs.coreutils}/bin/mkdir -p "$cache_dir"

    # The cache key is a hash of the absolute git root, which makes every
    # worktree its own ~600 MB graph and makes the key one-way: once a worktree
    # is deleted, nothing can tell that its cache entry is now unreachable, and
    # it is never evicted. Record the path the entry belongs to so a pruner can
    # test whether it still exists - see home/features/cache-hygiene.nix.
    printf '%s\n' "$root" > "$cache_dir/.source-path"

    export CBM_CACHE_DIR="$cache_dir"

    # codebase-memory-mcp's daemon rendezvous socket is a single machine-wide
    # namespace by default ($CBM_RUNTIME_DIR, default /tmp/cbm-daemon-<uid>),
    # independent of $CBM_CACHE_DIR: whichever repo's client starts the daemon
    # first "wins" it, and every other repo/worktree gets rejected with
    # "CBM could not start because the active account daemon uses a different
    # cache directory" until that daemon exits (DeusData/codebase-memory-mcp,
    # observed on v0.10.8 and v0.11.0). v0.11.0 exposes
    # CBM_RUNTIME_DIR as a supported override (confirmed via `strings` on the
    # installed binary: `env_vars = ["CBM_CACHE_DIR", "CBM_RUNTIME_DIR"]`), so
    # scope it per repo the same way CBM_CACHE_DIR is scoped above -- each
    # repo then gets its own daemon instead of contending for one. Kept short
    # (hash only, no nested repos/ dir) because Unix domain socket paths have
    # a ~104-byte limit on macOS and the daemon's .sock files live directly
    # under this directory.
    runtime_dir="/tmp/cbm-daemon-$(${pkgs.coreutils}/bin/id -u)-$hash"
    ${pkgs.coreutils}/bin/mkdir -p "$runtime_dir"
    export CBM_RUNTIME_DIR="$runtime_dir"

    # Upstream's daemon rendezvous/version-cohort lock has no PID-liveness
    # check on its stale-generation reclaim path (DeusData/codebase-memory-mcp
    # issue #2178, open as of v0.11.0): a hard-killed daemon leaves
    # cbm-<hash>.sock/.anc/.lock/.startup-v2.lock/.lifetime.lock and
    # cbm-version-cohort-*.lock files behind in $CBM_RUNTIME_DIR that wedge
    # every future client in *this repo's* scoped runtime dir with "CBM
    # daemon could not start within 30000 ms" / "pre-coordination or
    # unverified CBM generation is active" forever. Check with `lsof` on this
    # specific scoped runtime_dir rather than a global `pgrep` for the daemon
    # process name: now that each repo has its own runtime dir, another
    # repo's live daemon must not block cleanup of this repo's genuinely
    # stale files, and this repo's own live daemon (if any) always has open
    # file handles under its own runtime_dir.
    if [ -n "$(${pkgs.coreutils}/bin/ls -A "$runtime_dir" 2>/dev/null)" ] && [ -z "$(/usr/bin/lsof +D "$runtime_dir" 2>/dev/null)" ]; then
      ${pkgs.coreutils}/bin/rm -rf "''${runtime_dir:?}"/cbm-*
    fi

    "$cbm_bin" config set auto_index true >/dev/null 2>&1 || true

    exec "$cbm_bin" "$@"
  '';

  # pyghidra-mcp's `--project-path` defaults to the *relative* path
  # `pyghidra_mcp_projects`, so an unscoped launch creates a Ghidra project
  # directory inside whatever repo the spawning session's cwd happens to be --
  # the same write-inside-a-repo failure mode codebaseMemoryScopedWrapper
  # exists to prevent. Pin it to one absolute directory under $XDG_DATA_HOME
  # instead, so Ghidra projects accumulate in one place no matter which repo
  # the session started in and nothing is ever written into a working tree.
  #
  # The two exported variables are what PyGhidra needs to find Ghidra and a
  # JVM: nixpkgs' ghidra only prefixes its JDK onto PATH inside its own
  # `support/launch.sh` wrapper, which never runs here because PyGhidra starts
  # the JVM in-process through jpype. JAVA_HOME must track the `openjdk`
  # `pkgs/tools/security/ghidra/build.nix` builds against (openjdk25 as of
  # ghidra 12.1.4); a newer Ghidra pinned against a newer JDK needs this
  # bumped in the same pass.
  pyghidraMcpWrapper =
    let
      uvx = aiAgentsLib.mkUvxCommand {
        package = "pyghidra-mcp";
        version = mcpPackageVersions.pypi.pyghidraMcp;
      };
    in
    pkgs.writeShellScript "pyghidra-mcp-scoped" ''
      set -euo pipefail

      export GHIDRA_INSTALL_DIR=${pkgs.ghidra}/lib/ghidra
      export JAVA_HOME=${pkgs.openjdk25}

      project_dir="''${XDG_DATA_HOME:-$HOME/.local/share}/pyghidra-mcp/projects"
      ${pkgs.coreutils}/bin/mkdir -p "$project_dir"

      exec ${uvx.command} ${lib.escapeShellArgs uvx.args} \
        --transport stdio \
        --project-path "$project_dir" \
        "$@"
    '';

  platformType = types.enum aiAgentsLib.platforms;

  # Store-free launch recipe, filled in by aiAgentsLib.mkNpxCommand / mkUvxCommand next to the
  # store-pinned command/args; see windowsStdioCommand in ai-agents-lib.nix.
  mcpLauncherType = types.submodule ({ ... }: {
    options = {
      kind = mkOption {
        type = types.enum [ "npx" "uvx" "exe" ];
        default = "exe";
        description = "How the server is started without the Nix store: an npm package through npx, a PyPI package through uvx, or an executable already on PATH.";
      };

      package = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "npm or PyPI package name (npx and uvx launchers).";
      };

      version = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Exact package version (npx and uvx launchers); see aiAgentsLib.mcpPackageVersions.";
      };

      executable = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Executable the uvx launcher runs from the package, or the PATH executable of an exe launcher.";
      };

      extras = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Python package extras (uvx launcher).";
      };

      withPackages = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Additional requirement specs passed as uvx --with.";
      };

      args = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Server arguments after the package or executable.";
      };
    };
  });

  mcpServerTargetOverrideType = types.submodule ({ ... }: {
    options = {
      type = mkOption {
        type = types.nullOr transportType;
        default = null;
        description = "Target-specific MCP transport type override.";
      };

      url = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Target-specific HTTP endpoint override.";
      };

      command = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Target-specific stdio command override.";
      };

      args = mkOption {
        type = types.nullOr (types.listOf types.str);
        default = null;
        description = "Target-specific stdio arguments override.";
      };

      env = mkOption {
        type = types.attrsOf types.str;
        default = { };
        description = "Target-specific environment variables merged with the base environment.";
      };

      isolateWorkingDirectory = mkOption {
        type = types.nullOr types.bool;
        default = null;
        description = "Target-specific isolated working directory override.";
      };

      workingDirectory = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Target-specific working directory override.";
      };

      headers = mkOption {
        type = types.attrsOf types.str;
        default = { };
        description = "Target-specific HTTP headers merged with the base headers.";
      };

      bearerTokenEnvVar = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Target-specific bearer token environment variable override.";
      };

      inheritEnv = mkOption {
        type = types.nullOr (types.listOf types.str);
        default = null;
        description = "Target-specific inherited environment variable override.";
      };

      startupTimeoutSec = mkOption {
        type = types.nullOr types.int;
        default = null;
        description = "Target-specific MCP startup timeout override where supported.";
      };
    };
  });

  mcpServerType = types.submodule ({ ... }: {
    options = {
      enabled = mkOption {
        type = types.bool;
        default = true;
        description = "Whether this MCP server should be rendered for supported agent clients.";
      };

      type = mkOption {
        type = transportType;
        default = "http";
        description = "Neutral MCP transport type for per-tool renderers.";
      };

      url = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Streamable HTTP endpoint for HTTP MCP servers.";
      };

      command = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Command used to launch stdio MCP servers.";
      };

      args = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Arguments for stdio MCP servers.";
      };

      env = mkOption {
        type = types.attrsOf types.str;
        default = { };
        description = "Environment variables for stdio MCP servers.";
      };

      isolateWorkingDirectory = mkOption {
        type = types.bool;
        default = false;
        description = "Whether to launch this stdio MCP server from a stable per-server state directory instead of the invoking project directory.";
      };

      workingDirectory = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Explicit working directory for stdio MCP servers. When unset and isolateWorkingDirectory is enabled, a per-server state directory is used.";
      };

      headers = mkOption {
        type = types.attrsOf types.str;
        default = { };
        description = "Static headers for HTTP MCP servers.";
      };

      bearerTokenEnvVar = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Environment variable containing a bearer token for HTTP MCP servers that require bearer-token authentication.";
      };

      oauth = mkOption {
        type = types.bool;
        default = false;
        description = ''
          HTTP server that needs an interactive OAuth login. The FastMCP profile proxy has no
          login of its own, so mcp-profile-onboard writes a profile of such servers as direct
          HTTP entries for Codex, Claude Code and Cursor, and builds no proxy binary for it.
        '';
      };

      inheritEnv = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Environment variable names that should be inherited from the surrounding user session.";
      };

      startupTimeoutSec = mkOption {
        type = types.nullOr types.int;
        default = null;
        description = "MCP server startup timeout in seconds for clients that support it.";
      };

      targets = mkOption {
        type = types.listOf clientType;
        default = aiAgentsLib.clientTargets;
        description = "Agent clients that should receive this MCP definition.";
      };

      launcher = mkOption {
        type = types.nullOr mcpLauncherType;
        default = null;
        description = ''
          Store-free launch recipe for stdio servers, set by aiAgentsLib.mkNpxCommand and
          mkUvxCommand. Renderers for hosts with a Nix store ignore it and use `command`/`args`;
          the native Windows renderer (home/features/ai/windows-bundle.nix) uses only this.
        '';
      };

      platforms = mkOption {
        type = types.listOf platformType;
        default = aiAgentsLib.platforms;
        description = ''
          Platforms this server may be rendered for. The renderers of a host with a Nix store
          are scoped by `targets` alone, so a server with non-empty `targets` must list that
          host's own platform (asserted). `windows` decides whether the native Windows bundle
          may carry it, which requires a `launcher` for stdio servers.
        '';
      };

      targetOverrides = mkOption {
        # One override block per client, generated from the client list so a new client
        # cannot end up with a `targets` entry its renderer cannot customize.
        type = types.submodule ({ ... }: {
          options = builtins.listToAttrs (map (target: {
            name = target;
            value = mkOption {
              type = mcpServerTargetOverrideType;
              default = { };
              description = "${aiAgentsLib.clientLabels.${target}}-specific MCP server overrides.";
            };
          }) aiAgentsLib.clientTargets);
        });
        default = { };
        description = "Target-specific MCP server overrides. Scalars and lists replace base values; env and headers merge.";
      };
    };

  });
in
{
  imports = [
    (mkAliasOptionModule [ "codexManaged" "enable" ] [ "aiAgents" "codex" "managed" "enable" ])
    (mkAliasOptionModule [ "codexManaged" "requirements" "enable" ] [ "aiAgents" "codex" "requirements" "enable" ])
    (mkAliasOptionModule [ "codexManaged" "requirements" "settings" ] [ "aiAgents" "codex" "requirements" "settings" ])
  ];

  options.aiAgents = {
    enable = mkEnableOption "shared AI agent defaults" // {
      default = true;
    };

    targets = {
      codex.enable = mkEnableOption "Codex configuration rendering" // {
        default = true;
      };

      claude.enable = mkEnableOption "Claude Code configuration rendering" // {
        default = true;
      };

      cursor.enable = mkEnableOption "Cursor configuration rendering" // {
        default = true;
      };

      vibe.enable = mkEnableOption "Mistral Vibe configuration rendering" // {
        default = true;
      };

      # OpenCode's shared MCP definitions are rendered into its system config layer
      # (hosts/shared/opencode.nix), which only a NixOS/nix-darwin host can write -- the
      # same scope as Codex's /etc/codex/managed_config.toml.
      opencode.enable = mkEnableOption "OpenCode configuration rendering" // {
        default = true;
      };

      pi.enable = mkEnableOption "Pi configuration rendering" // {
        default = true;
      };
    };

    crawl4ai = {
      port = mkOption {
        type = types.port;
        default = 11235;
        description = "Loopback port for the local Crawl4AI API/MCP server.";
      };

      apiTokenEnvVar = mkOption {
        type = types.str;
        default = "CRAWL4AI_API_TOKEN";
        description = "Environment variable containing the Crawl4AI API bearer token.";
      };

      serverUrl = mkOption {
        type = types.str;
        readOnly = true;
        default = "http://127.0.0.1:${toString config.aiAgents.crawl4ai.port}";
        description = "Loopback Crawl4AI API server URL derived from aiAgents.crawl4ai.port.";
      };

      mcpSseUrl = mkOption {
        type = types.str;
        readOnly = true;
        default = "${config.aiAgents.crawl4ai.serverUrl}/mcp/sse";
        description = "Crawl4AI MCP SSE URL derived from aiAgents.crawl4ai.serverUrl.";
      };
    };

    # Servers that keep the default `targets` are natively registered for every client:
    # universal, cheap, no meaningful downside to loading every session. Everything else is
    # `targets = [ ]` (defined, but not natively pushed to any client) and reachable only by
    # explicitly opting into one of the `mcpProfiles` below -- see that option's own comment
    # for why.
    mcpServers = mkOption {
      type = types.attrsOf mcpServerType;
      default = {
        # Single-purpose (OpenAI API docs only) -- not natively registered,
        # reachable via aiAgents.mcpProfiles.openai-api.
        openaiDeveloperDocs = {
          type = "http";
          url = "https://developers.openai.com/mcp";
          targets = [ ];
        };
        context7 = mkNpxMcpServer
          {
            # Optional auth via CONTEXT7_API_KEY is still inherited below; the
            # executable itself is pinned so startup does not drift by session.
            package = "@upstash/context7-mcp";
            version = mcpPackageVersions.npm.context7;
          } // {
          inheritEnv = [ "CONTEXT7_API_KEY" ];
        };
        # GitHub's authorization server does not support dynamic client
        # registration, so a browser login needs a pre-registered OAuth app
        # per client. Every client sends the gh CLI's own login token instead:
        # home/features/secrets/default.nix exports GITHUB_MCP_TOKEN from
        # `gh auth token`, so `gh auth login` is the only setup step.
        github = {
          type = "http";
          url = "https://api.githubcopilot.com/mcp/";
          bearerTokenEnvVar = "GITHUB_MCP_TOKEN";
        };
        # Browser automation -- not natively registered, reachable together via
        # aiAgents.mcpProfiles.web.
        chrome-devtools = mkNpxMcpServer
          {
            # --chromeArg flags disable GPU-accelerated rendering. Without them,
            # Chrome's GPU process crashes macOS's MTLCompilerService (Metal
            # shader compiler XPC service aborts with SIGABRT/llvm fatal error),
            # which kills the renderer mid-load and leaves every page at
            # about:blank with zero console/network activity. Confirmed via a
            # direct chrome-headless-shell repro on 2026-07-22.
            package = "chrome-devtools-mcp";
            version = mcpPackageVersions.npm.chromeDevtools;
            args = [
              "--chromeArg=--disable-gpu"
              "--chromeArg=--disable-software-rasterizer"
            ];
          } // {
          targets = [ ];
        };
        puppeteer = mkNpxMcpServer
          {
            package = "puppeteer-mcp-server";
            version = mcpPackageVersions.npm.puppeteer;
          } // {
          isolateWorkingDirectory = true;
          # The isolated working directory is a POSIX launcher script (renderStdioCommand).
          platforms = [ "linux" "darwin" ];
          targets = [ ];
        };
        # JS-capable crawling and extraction -- not natively registered. It is
        # reachable through aiAgents.mcpProfiles.web-crawl after the local,
        # token-protected Crawl4AI server is started explicitly.
        crawl4ai = {
          type = "sse";
          url = config.aiAgents.crawl4ai.mcpSseUrl;
          bearerTokenEnvVar = config.aiAgents.crawl4ai.apiTokenEnvVar;
          # The loopback server is started by a Nix-provided helper (crawl4ai-server).
          platforms = [ "linux" "darwin" ];
          targets = [ ];
        };
        fetch = mkUvxMcpServer {
          package = "mcp-server-fetch";
          version = mcpPackageVersions.pypi.fetch;
        };
        # @modelcontextprotocol/server-memory defaults to storing memory.jsonl
        # next to its own installed package, not per-repo -- it's already a
        # single global scratchpad shared across every repo/client regardless
        # of targets here. That surprising global-by-default behavior is why
        # it stays an explicit opt-in (aiAgents.mcpProfiles.scratchpad) rather
        # than natively loaded everywhere.
        memory = mkNpxMcpServer
          {
            package = "@modelcontextprotocol/server-memory";
            version = mcpPackageVersions.npm.memory;
          } // {
          targets = [ ];
        };
        sequential-thinking = mkNpxMcpServer {
          package = "@modelcontextprotocol/server-sequential-thinking";
          version = mcpPackageVersions.npm.sequentialThinking;
        };
        time = mkUvxMcpServer {
          package = "mcp-server-time";
          version = mcpPackageVersions.pypi.time;
        };
        # Single-purpose (Jira/Confluence) -- not natively registered,
        # reachable via aiAgents.mcpProfiles.atlassian.
        atlassian = {
          type = "http";
          url = "https://mcp.atlassian.com/v1/mcp/authv2";
          oauth = true;
          targets = [ ];
        };
        codebase-memory = {
          type = "stdio";
          # codebaseMemoryScopedWrapper (above) resolves a per-repo CBM_CACHE_DIR
          # from the git root of the spawning session's cwd, so this is safe to
          # register natively -- no cross-repo cache bleed, no per-repo
          # onboarding, no file ever written inside a repo. Cursor has no
          # documented per-project stdio MCP config path in this repo's other
          # native entries, so it's left out here too, same as elsewhere.
          command = "${codebaseMemoryScopedWrapper}";
          # The scoping wrapper is a bash script around a Nix-installed binary.
          platforms = [ "linux" "darwin" ];
          targets = [ "codex" "claude" "vibe" "opencode" "pi" ];
        };
        headroom = mkUvxMcpServer {
          # The MCP command imports proxy modules at CLI registration time.
          # Keep proxy extras present too, or fastapi can be missing before
          # the MCP initialize handshake even starts.
          package = "headroom-ai";
          version = mcpPackageVersions.pypi.headroom;
          executable = "headroom";
          extras = [ "mcp" "proxy" ];
          args = [ "mcp" "serve" ];
        } // {
          # Pairs with the supervised compression proxy (home/features/ai/headroom.nix), which
          # only a Nix host runs.
          platforms = [ "linux" "darwin" ];
        };
        # Heaviest tool surface + slowest startup (LSP indexing) of any server
        # here -- only valuable during active code-navigation sessions, not
        # every session. Not natively registered, reachable via
        # aiAgents.mcpProfiles.nix-dotfiles (or any other profile that opts
        # in). Profile rendering uses this base definition as-is (the
        # targetOverrides below are keyed by client and only ever apply to the
        # native per-client renderers, never to the profile gateway) -- i.e.
        # every profile gets the `--context=codex` variant.
        serena = {
          type = "stdio";
          command = "serena";
          args = [ "start-mcp-server" "--project-from-cwd" "--context=codex" "--open-web-dashboard" "False" ];
          startupTimeoutSec = 15;
          # `serena` is the Nix package from the serena flake input (home/features/ai/serena.nix).
          platforms = [ "linux" "darwin" ];
          targets = [ ];
          targetOverrides = {
            claude.args = [ "start-mcp-server" "--context=claude-code" "--project-from-cwd" "--open-web-dashboard" "False" ];
            cursor.args = [ "start-mcp-server" "--context=ide" "--project-from-cwd" "--open-web-dashboard" "False" ];
          };
        };
      } // lib.optionalAttrs aiAgentsLib.ghidraSupported {
        # Headless binary reverse engineering (decompile, disassemble, xrefs,
        # callgraphs) over a local Ghidra install -- not natively registered,
        # reachable via aiAgents.mcpProfiles.reverse-engineering. ~25 tools for
        # a job that only comes up when there is a binary and no source, so it
        # stays an explicit opt-in. Upstream Ghidra ships no MCP server;
        # pyghidra-mcp (Apache-2.0, PyPI) is the headless, stdio-transport
        # bridge, which needs no listening socket and no Ghidra GUI extension
        # installed outside Nix.
        #
        # Write-capable: rename_function, rename_variable, set_variable_type,
        # set_function_prototype and set_comment mutate the Ghidra project
        # database under $XDG_DATA_HOME, never the analyzed binary itself.
        pyghidra-mcp = {
          type = "stdio";
          command = "${pyghidraMcpWrapper}";
          # First launch resolves the uvx environment and starts a JVM.
          startupTimeoutSec = 30;
          # The wrapper exports the Nix ghidra and JDK store paths.
          platforms = [ "linux" "darwin" ];
          targets = [ ];
        };
      };
      description = "Neutral cross-tool MCP server definitions rendered for each supported agent.";
    };

    mcpProfiles = mkOption {
      type = types.attrsOf (types.submodule {
        options = {
          servers = mkOption {
            type = types.listOf types.str;
            description = "Names of aiAgents.mcpServers entries aggregated into this profile, without the ones every enabled client already has natively.";
          };

          description = mkOption {
            type = types.str;
            default = "";
            description = "Human-readable description shown by mcp-profile-status.";
          };
        };
      });
      default = {
        nix-dotfiles = {
          servers = [ "serena" ];
          description = "Editing this repo -- adds Nix-aware LSP code navigation.";
        };
        web = {
          servers = [ "chrome-devtools" "puppeteer" ];
          description = "Browser automation / frontend work.";
        };
        web-crawl = {
          servers = [ "crawl4ai" ];
          description = "Explicit Crawl4AI site crawling/extraction; requires local crawl4ai-server.";
        };
        atlassian = {
          servers = [ "atlassian" ];
          description = "Jira/Confluence-integrated repos -- needs an OAuth login, so mcp-profile-onboard writes direct HTTP entries and there is no proxy binary.";
        };
        openai-api = {
          servers = [ "openaiDeveloperDocs" ];
          description = "OpenAI API integration work.";
        };
        scratchpad = {
          servers = [ "memory" ];
          description = "Opt-in cross-repo notes -- memory.jsonl is global by upstream design, not per-repo.";
        };
      } // lib.optionalAttrs aiAgentsLib.ghidraSupported {
        reverse-engineering = {
          servers = [ "pyghidra-mcp" ];
          description = "Binary reverse engineering -- headless Ghidra decompile/xref/callgraph tools; needs the ghidra package (ghidra-status).";
        };
      };
      description = ''
        Named, on-demand compositions of aiAgents.mcpServers, aggregated by a
        FastMCP proxy (home/features/ai/mcp-profiles.nix -- one
        `mcp-profile-<name>` binary per entry here) into a single stdio
        endpoint. Each profile is spawned fresh per client invocation --
        never a persistent or shared process, so member servers keep the
        same per-invocation isolation they already have today (see the MCP
        gateway sharing discussion this option's design is based on).
        Each server's `targets`/`enabled` fields govern direct native
        registration into the clients above. Profiles are a separate, explicit
        opt-in for servers that are safe to aggregate through `mcp-profile-*`.
        A profile holds only what native registration does not already give
        every enabled client: a second copy costs context in each session, and
        its tools carry other names (`mcp__mcp-profile-web__github_*`), which
        permission rules written for the native ones do not match. A repo pulls
        a profile in with one committed stdio entry in its own project-native
        MCP config (`.mcp.json`,
        `.cursor/mcp.json`, `.codex/config.toml`, `.vibe/config.toml`,
        `.opencode/opencode.json`, `.pi/mcp.json`),
        e.g. `{ "command": "mcp-profile-nix-dotfiles" }`.
      '';
    };

    codex.requirements = {
      enable = mkEnableOption "managed Codex requirements" // {
        default = true;
      };

      settings = mkOption {
        type = types.attrs;
        default = { };
        description = "Structured contents for Codex requirements settings.";
      };
    };

    codex.managed.enable = mkEnableOption "system-managed Codex policy under /etc/codex, and managed_config.toml in the native Windows AI bundle" // {
      default = true;
    };

    claude.managedMcp = {
      enable = mkEnableOption "managed Claude Code MCP file";

      settings = mkOption {
        type = types.attrs;
        default = { };
        description = "Additional JSON merged into Claude Code's managed-mcp.json when enabled.";
      };
    };

    claude.managed.enable = mkEnableOption "system-managed Claude Code policy under the platform policy path" // {
      default = false;
    };

    claude.managed.settings = mkOption {
      type = types.attrs;
      default = { };
      description = ''
        Structured contents for Claude Code's managed-settings.json (macOS:
        /Library/Application Support/ClaudeCode/managed-settings.json; Linux:
        /etc/claude-code/managed-settings.json), written when `claude.managed.enable`
        is true. Empty by default: a managed policy takes precedence over even
        user settings, so forcing ANTHROPIC_BASE_URL/AUTH_TOKEN/API_KEY/model
        here for local-Ollama routing would silently disable claude.ai
        subscription connectors and Remote Control for anyone the policy
        applies to, with no easy user-level override (see
        home/features/ai/agent-configs.nix for the same trade-off already made
        at the user-settings layer).
      '';
    };

    headroom.proxies = mkOption {
      type = types.attrsOf (types.submodule ({ config, ... }: {
        options = {
          port = mkOption {
            type = types.port;
            description = "Port this Headroom compression-proxy instance (home/features/ai/headroom.nix) binds to.";
          };

          url = mkOption {
            type = types.str;
            readOnly = true;
            default = "http://127.0.0.1:${toString config.port}";
            description = "Full base URL for this proxy instance, derived from `port`.";
          };

          anthropicTargetUrl = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = ''
              Upstream for the Anthropic-wire route (/v1/messages). Null
              leaves Headroom's own default (real Anthropic) in place.
            '';
          };

          openaiTargetUrl = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = ''
              Upstream for the OpenAI-compatible wire routes
              (/v1/chat/completions, /v1/responses). Null leaves Headroom's
              own default (real OpenAI) in place.
            '';
          };
        };
      }));
      default = {
        # Codex's real-OpenAI traffic, compressed. `openaiTargetUrl` is left null
        # (Headroom's own default: real OpenAI) -- only `anthropicTargetUrl` or
        # `openaiTargetUrl` need setting here, and only when routing that wire
        # protocol somewhere other than the real provider.
        shared = {
          port = 8787;
        };
        # Vibe's Mistral Cloud traffic needs its own instance/port: it's also
        # OpenAI-compatible wire format, but to a *different* upstream than
        # Codex's real OpenAI, and a single proxy process only ever forwards
        # that route to one place.
        vibe = {
          port = 8788;
          openaiTargetUrl = "https://api.mistral.ai";
        };
      };
      description = ''
        Declarative registry of Headroom compression-proxy instances
        (home/features/ai/headroom.nix): one launchd-managed process/port per
        attrset entry. headroom.nix itself has zero per-tool knowledge -- it
        just spins up whatever's declared here -- so onboarding a future
        provider that needs OpenAI/Anthropic-wire compression to a
        *different* upstream than the ones already covered is exactly one
        new attrset entry here, plus pointing that consumer's own base-URL
        config at `<entry>.url`, never a change to headroom.nix itself.
        Every consumer (hosts/shared/claude-code.nix, codex.nix,
        home/features/ai/agent-configs.nix, vibe.nix) reads its proxy's URL
        from here, so each one is only ever defined once.
      '';
    };
  };

  config = {
    assertions =
      # A client without a command would make llm-doctor skip it silently (the loop is
      # generated from clientCommands), and a command for a client that does not exist
      # would be checked for nobody.
      [{
        assertion =
          builtins.all (target: aiAgentsLib.clientCommands ? ${target}) aiAgentsLib.clientTargets
          && builtins.length (builtins.attrNames aiAgentsLib.clientCommands) == builtins.length aiAgentsLib.clientTargets;
        message = "hosts/shared/ai-agents-lib.nix clientCommands must have exactly one command for every entry in clientTargets.";
      }]
      ++ lib.mapAttrsToList
        (name: server: {
          assertion =
            if server.type == "stdio" then
              server.command != null
            else
              server.url != null;
          message =
            if server.type == "stdio" then
              "aiAgents.mcpServers.${name}.command must be set for stdio MCP servers."
            else
              "aiAgents.mcpServers.${name}.url must be set for ${server.type} MCP servers.";
        })
        config.aiAgents.mcpServers
      ++ lib.mapAttrsToList
        (name: server: {
          assertion = !server.oauth || aiAgentsLib.isUrlTransport server;
          message = "aiAgents.mcpServers.${name}.oauth is only supported for http and sse MCP servers.";
        })
        config.aiAgents.mcpServers
      ++ lib.mapAttrsToList
        (name: server: {
          assertion = server.type == "stdio" || (!server.isolateWorkingDirectory && server.workingDirectory == null);
          message = "aiAgents.mcpServers.${name}.isolateWorkingDirectory and workingDirectory are only supported for stdio MCP servers.";
        })
        config.aiAgents.mcpServers
      ++ lib.mapAttrsToList
        (name: server: {
          assertion = server.workingDirectory == null || builtins.substring 0 1 server.workingDirectory == "/";
          message = "aiAgents.mcpServers.${name}.workingDirectory must be an absolute path.";
        })
        config.aiAgents.mcpServers
      # pi validates mcp.json against the schema it ships (additionalProperties: false)
      # and skips an invalid entry at load instead of failing loudly, so a server it
      # cannot represent must fail here, at eval. Its server-name pattern and its lack of
      # SSE support are both stated in that schema and in its docs/mcp.md.
      ++ lib.concatLists (lib.mapAttrsToList
        (name: server:
          lib.optionals (builtins.elem "pi" server.targets) [
            {
              assertion = builtins.match "^[A-Za-z0-9_-]+$" name != null;
              message = "aiAgents.mcpServers.${name}: pi server names may contain only letters, digits, _ and -; rename the server or remove \"pi\" from its targets.";
            }
            {
              assertion = server.type != "sse";
              message = "aiAgents.mcpServers.${name}: pi rejects the legacy SSE transport; use type = \"http\" or remove \"pi\" from its targets.";
            }
          ])
        config.aiAgents.mcpServers)
      # The renderers of this host filter by `targets` only, so `platforms` has to agree with
      # them instead of being silently ignored.
      ++ lib.mapAttrsToList
        (name: server: {
          assertion = server.targets == [ ] || builtins.elem aiAgentsLib.hostPlatformName server.platforms;
          message = "aiAgents.mcpServers.${name}.platforms must include \"${aiAgentsLib.hostPlatformName}\" while aiAgents.mcpServers.${name}.targets is non-empty: this host renders every targeted server.";
        })
        config.aiAgents.mcpServers
      # A server that may reach native Windows needs a form Windows can run: no store path, no
      # POSIX launcher script, no per-target command that only a Nix host can resolve.
      ++ lib.concatLists (lib.mapAttrsToList
        (name: server:
          let
            l = server.launcher;
            overridden = builtins.filter
              (target: server.targetOverrides.${target}.command != null || server.targetOverrides.${target}.args != null)
              aiAgentsLib.windowsClientTargets;
          in
          lib.optionals (server.type == "stdio" && builtins.elem "windows" server.platforms) [
            {
              assertion = l != null;
              message = "aiAgents.mcpServers.${name}.launcher must be set (use aiAgentsLib.mkNpxCommand or mkUvxCommand) because aiAgents.mcpServers.${name}.platforms includes \"windows\"; otherwise remove \"windows\" from its platforms.";
            }
            {
              assertion = l == null || (if l.kind == "exe" then l.executable != null else l.package != null && l.version != null);
              message = "aiAgents.mcpServers.${name}.launcher needs package and version (npx, uvx) or executable (exe).";
            }
            {
              assertion = l == null || l.kind != "uvx" || l.executable != null;
              message = "aiAgents.mcpServers.${name}.launcher.executable must be set for a uvx launcher.";
            }
            {
              # Effective values: a per-target override can set them too.
              assertion = builtins.all
                (target:
                  let effective = aiAgentsLib.effectiveServerFor target server;
                  in !effective.isolateWorkingDirectory && effective.workingDirectory == null)
                aiAgentsLib.windowsClientTargets;
              message = "aiAgents.mcpServers.${name}: isolateWorkingDirectory and workingDirectory need the POSIX launcher script; remove \"windows\" from aiAgents.mcpServers.${name}.platforms.";
            }
            {
              assertion = overridden == [ ];
              message = "aiAgents.mcpServers.${name}.targetOverrides.{${lib.concatStringsSep "," overridden}}.command/args must stay unset while aiAgents.mcpServers.${name}.platforms includes \"windows\": the Windows renderer starts the server from `launcher` only.";
            }
          ])
        config.aiAgents.mcpServers)
      ++ lib.concatMap
        (profileName:
          let
            profile = config.aiAgents.mcpProfiles.${profileName};
            unknown = builtins.filter (s: !(config.aiAgents.mcpServers ? ${s})) profile.servers;
            enabledClients = builtins.filter
              (target: config.aiAgents.enable && config.aiAgents.targets.${target}.enable)
              aiAgentsLib.clientTargets;
            isNativeEverywhere = server:
              server.enabled && enabledClients != [ ]
              && builtins.all (target: builtins.elem target server.targets) enabledClients;
            redundant = builtins.filter
              (s: config.aiAgents.mcpServers ? ${s} && isNativeEverywhere config.aiAgents.mcpServers.${s})
              profile.servers;
            oauthServers = builtins.filter
              (s: config.aiAgents.mcpServers ? ${s} && config.aiAgents.mcpServers.${s}.oauth)
              profile.servers;
          in
          [{
            assertion = unknown == [ ];
            message =
              "aiAgents.mcpProfiles.${profileName}.servers references unknown aiAgents.mcpServers: "
              + builtins.concatStringsSep ", " unknown;
          }
            {
              # A server that only some enabled clients have natively stays allowed: the
              # profile is how the others reach it.
              assertion = redundant == [ ];
              message =
                "aiAgents.mcpProfiles.${profileName}.servers must not list servers that every enabled client already has natively: "
                + builtins.concatStringsSep ", " redundant;
            }
            {
              # Onboarding replaces the proxy entry of an OAuth profile with direct entries,
              # so a proxied server in the same profile would have no entry left.
              assertion = oauthServers == [ ] || oauthServers == profile.servers;
              message =
                "aiAgents.mcpProfiles.${profileName}.servers must not mix OAuth servers with proxied servers: "
                + builtins.concatStringsSep ", " oauthServers;
            }])
        (builtins.attrNames config.aiAgents.mcpProfiles);
  };
}
