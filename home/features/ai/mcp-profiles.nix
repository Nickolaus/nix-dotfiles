{ lib, osConfig ? { }, pkgs, ... }:
let
  inherit (lib) optionalAttrs optionalString;

  aiAgentsLib = import ../../../hosts/shared/ai-agents-lib.nix { inherit lib pkgs; };

  aiCfg = if osConfig ? aiAgents then osConfig.aiAgents else null;
  profiles = if aiCfg != null then aiCfg.mcpProfiles else { };
  profileNames = builtins.attrNames profiles;

  # FastMCP's own MCPConfig schema uses "transport" for HTTP backends (not
  # "type", which is what home/features/ai/agent-configs.nix's
  # renderMcpServerForJson emits for Cursor/Claude) -- this is its own small
  # renderer rather than a copy of that one. `inheritEnv`/`bearerTokenEnvVar`
  # are passed through as plain metadata (server names, never resolved
  # secret values) instead of being expanded here at eval time, so nothing
  # ever lands in the Nix store -- mcp-profile-gateway.py resolves them from
  # its own ambient environment at run time, the same trust boundary Claude
  # Code's own MCP rendering already relies on for inherited session env.
  renderProfileServerManifest = name: rawServer:
    if aiAgentsLib.isUrlTransport rawServer then
      { transport = rawServer.type; url = rawServer.url; }
      // optionalAttrs (rawServer.headers != { }) { headers = rawServer.headers; }
      // optionalAttrs (rawServer.bearerTokenEnvVar != null) { bearerTokenEnvVar = rawServer.bearerTokenEnvVar; }
    else
      aiAgentsLib.renderStdioCommand name rawServer
      // optionalAttrs (rawServer.args != [ ]) { args = rawServer.args; }
      // optionalAttrs (rawServer.env != { }) { env = rawServer.env; }
      // optionalAttrs (rawServer.inheritEnv != [ ]) { inheritEnv = rawServer.inheritEnv; };

  mkServerManifest = name: serverNames:
    pkgs.writeText "mcp-profile-${name}.json" (builtins.toJSON {
      mcpServers = builtins.listToAttrs (map
        (serverName: {
          name = serverName;
          value = renderProfileServerManifest serverName aiCfg.mcpServers.${serverName};
        })
        serverNames);
    });

  mkProfileManifest = profileName: profile:
    mkServerManifest profileName profile.servers;

  # Codex, Claude Code and Cursor handle OAuth for HTTP MCP servers natively. Do not
  # hide those behind the FastMCP stdio profile proxy: it has no login of its own, so
  # the server answers 401, the proxy skips it, and `codex mcp login <name>` has no real
  # remote HTTP server to authenticate. Onboarding writes a profile of `oauth` servers
  # as direct HTTP entries for those three clients and skips Vibe, OpenCode and Pi,
  # whose login for them is not verified here; such a profile gets no proxy binary.
  # Every other profile goes through the proxy.
  # https://github.com/PrefectHQ/fastmcp/blob/v4.2.11/docs/servers/providers/proxy.mdx#connection-semantics
  # https://code.claude.com/docs/en/mcp
  # https://docs.cursor.com/advanced/model-context-protocol
  # Guarded like `profiles` above: standalone Home Manager has no `osConfig`,
  # so `aiCfg` is null and there are no host-level MCP servers to point at.
  # hosts/shared/ai-agents.nix asserts that a profile never mixes OAuth and proxied servers.
  isOauthProfile = profile:
    profile.servers != [ ]
    && builtins.all (s: aiCfg.mcpServers ? ${s} && aiCfg.mcpServers.${s}.oauth) profile.servers;
  directProfileServers = lib.mapAttrs
    (_: profile: lib.genAttrs profile.servers (s: { url = aiCfg.mcpServers.${s}.url; }))
    (lib.filterAttrs (_: isOauthProfile) profiles);
  proxiedProfileNames = builtins.filter (name: !(directProfileServers ? ${name})) profileNames;

  # Shell snippet shared by onboarding and offboarding: sets $direct_json for $profile to
  # its direct HTTP entries, or to `{}` for a profile that goes through the proxy.
  directJsonLookup = ''
    direct_json='{}'
    case "$profile" in
    ${lib.concatMapStrings (profileName: ''
      ${profileName}) direct_json=${lib.escapeShellArg (builtins.toJSON directProfileServers.${profileName})} ;;
    '') (builtins.attrNames directProfileServers)}
    esac
  '';

  # One shared script for every profile: reads the pre-resolved, build-time
  # manifest named by argv[1], resolves inheritEnv/bearerTokenEnvVar from its
  # own environment at run time, and proxies the composed server set over
  # stdio via FastMCP -- fastmcp isn't in nixpkgs (same situation as
  # headroom-ai/mcp-server-fetch/mcp-server-time), so `uv run` resolves it
  # from the PEP 723 header of mcp-profile-gateway.py rather than a Nix-packaged interpreter
  # (contrast home/features/ai/vibe.nix's tomlkit script, which uses
  # pkgs.python3.withPackages precisely because tomlkit *is* packaged).
  #
  # Uses StatefulProxyClient/new_stateful instead of the create_proxy()
  # convenience wrapper: create_proxy's default factory for a dict/MCPConfig
  # target opens a brand-new backend connection per tool call (by design, to
  # stop state leaking between unrelated requests), which respawns a fresh
  # backend process on every call -- fatal for any stateful backend server
  # (e.g. a browser automation server: each tool call would get a new,
  # blank browser instead of the one a prior call navigated). new_stateful
  # instead caches one backend client per incoming client session and reuses
  # it for every tool call in that session, tearing it down only when the
  # session ends.
  #
  # Tool names and this session handling both come from FastMCP, and client
  # allow/deny rules match on the tool names, so the version is pinned in
  # hosts/shared/ai-agents-lib.nix like every other MCP package.
  # The lock next to the script pins every transitive dependency by hash; `uv run --locked`
  # refuses to run when it no longer matches the script's fastmcp pin. Re-lock with
  # scripts/lock-mcp-gateway.sh (update-system.sh does it after bumping the pins).
  # https://docs.astral.sh/uv/guides/scripts/#locking-dependencies
  gatewayDir = pkgs.runCommand "mcp-profile-gateway" { } ''
    mkdir -p $out
    cp ${pkgs.replaceVars ./mcp-profile-gateway.py {
      fastmcpVersion = aiAgentsLib.mcpPackageVersions.pypi.fastmcp;
    }} $out/mcp-profile-gateway.py
    cp ${./mcp-profile-gateway.py.lock} $out/mcp-profile-gateway.py.lock
  '';
  lockedFastmcpVersion = (builtins.head (builtins.filter (p: p.name == "fastmcp")
    (fromTOML (builtins.readFile ./mcp-profile-gateway.py.lock)).package)).version;

  # Spawned fresh per client invocation, exits when the client session ends --
  # never a persistent or shared process. That's a deliberate correctness
  # choice, not just the simple option: a shared/persistent backend would
  # multiplex unrelated repos onto the same Serena LSP workspace, the same
  # browser session (puppeteer/chrome-devtools), or the same in-process state
  # of any future stateful server, causing exactly the cross-repo "ghosting"
  # that a per-invocation process boundary avoids for free.
  mkProfileBinary = profileName: profile:
    pkgs.writeShellScriptBin "mcp-profile-${profileName}" ''
      set -euo pipefail
      exec ${pkgs.uv}/bin/uv run --locked --script ${gatewayDir}/mcp-profile-gateway.py \
        ${mkProfileManifest profileName profile} ${lib.escapeShellArg profileName}
    '';

  profileOnlyServers = builtins.attrNames (lib.filterAttrs
    (_: server: server.enabled && server.targets == [ ])
    (if aiCfg != null then aiCfg.mcpServers else { }));

  # Codex (`[mcp_servers.<name>]` dict-of-tables) and Vibe (`[[mcp_servers]]`
  # array-of-tables keyed by a `name` field) use different TOML shapes for the
  # same concept -- mirrors the schema each already gets from
  # agent-configs.nix's restoreCodexUserConfig / vibe.nix's mergeScript, so
  # onboarding writes into the exact same structure those files expect.
  # Same shared `tomlkitPython` derivation vibe.nix's own tomlkit script uses
  # (hosts/shared/ai-agents-lib.nix) -- one declaration, no new closure.
  onboardPython = aiAgentsLib.tomlkitPython;

  onboardCodexScript = pkgs.writeText "mcp-profile-onboard-codex.py" ''
    import json
    import sys

    import tomlkit

    config_path, name, command = sys.argv[1], sys.argv[2], sys.argv[3]
    direct_entries = json.loads(sys.argv[4]) if len(sys.argv) > 4 else {}

    try:
        with open(config_path) as f:
            doc = tomlkit.parse(f.read())
    except FileNotFoundError:
        doc = tomlkit.document()

    servers = doc.get("mcp_servers")
    if servers is None:
        servers = tomlkit.table()
        doc["mcp_servers"] = servers

    if direct_entries:
        if name in servers:
            del servers[name]

        for server_name, server in direct_entries.items():
            table = tomlkit.table()
            for key, value in server.items():
                table[key] = value
            servers[server_name] = table
    else:
        table = tomlkit.table()
        table["command"] = command
        servers[name] = table

    with open(config_path, "w") as f:
        f.write(tomlkit.dumps(doc))
  '';

  onboardVibeScript = pkgs.writeText "mcp-profile-onboard-vibe.py" ''
    import sys

    import tomlkit

    config_path, name, command = sys.argv[1], sys.argv[2], sys.argv[3]

    try:
        with open(config_path) as f:
            doc = tomlkit.parse(f.read())
    except FileNotFoundError:
        doc = tomlkit.document()

    existing = doc.get("mcp_servers", [])
    kept = [item for item in existing if item.get("name") != name]

    array = tomlkit.aot()
    for item in kept:
        array.append(item)

    table = tomlkit.table()
    table["name"] = name
    table["transport"] = "stdio"
    table["command"] = command
    array.append(table)

    doc["mcp_servers"] = array

    with open(config_path, "w") as f:
        f.write(tomlkit.dumps(doc))
  '';

  offboardCodexScript = pkgs.writeText "mcp-profile-offboard-codex.py" ''
    import json
    import os
    import sys

    import tomlkit

    config_path, name, tracked_mode = sys.argv[1], sys.argv[2], sys.argv[3]
    direct_entries = json.loads(sys.argv[4]) if len(sys.argv) > 4 else {}
    tracked = tracked_mode == "tracked"

    try:
        with open(config_path) as f:
            doc = tomlkit.parse(f.read())
    except FileNotFoundError:
        print("missing")
        raise SystemExit(0)

    changed = False
    servers = doc.get("mcp_servers")
    names = [name] + list(direct_entries.keys())
    if servers is not None:
        for server_name in names:
            if server_name in servers:
                del servers[server_name]
                changed = True

        if len(list(servers.keys())) == 0:
            del doc["mcp_servers"]

    rendered = tomlkit.dumps(doc).strip()
    if rendered == "":
        if tracked:
            print("restore-tracked" if changed else "empty")
            raise SystemExit(0)
        os.remove(config_path)
        print("deleted" if changed else "empty")
        raise SystemExit(0)

    with open(config_path, "w") as f:
        f.write(tomlkit.dumps(doc))

    print("updated" if changed else "unchanged")
  '';
in
{
  assertions = [{
    assertion = lockedFastmcpVersion == aiAgentsLib.mcpPackageVersions.pypi.fastmcp;
    message = "home/features/ai/mcp-profile-gateway.py.lock locks fastmcp ${lockedFastmcpVersion}, but hosts/shared/ai-agents-lib.nix pins ${aiAgentsLib.mcpPackageVersions.pypi.fastmcp}: run scripts/lock-mcp-gateway.sh.";
  }];

  home.packages =
    (map (name: mkProfileBinary name profiles.${name}) proxiedProfileNames)
    ++ [
      (pkgs.writeShellScriptBin "mcp-profile-status" ''
        set -euo pipefail

        echo "Declared MCP profiles (aiAgents.mcpProfiles) -- each is spawned fresh per"
        echo "invocation, never a persistent or shared process (no cross-repo process"
        echo "sharing by design; see hosts/shared/ai-agents.nix for the full rationale):"
        echo
        ${lib.concatMapStringsSep "\n" (name: ''
          echo "  ${if directProfileServers ? ${name} then "${name} (direct HTTP entries via mcp-profile-onboard, no proxy binary)" else "mcp-profile-${name}"}"
          echo "    servers: ${lib.concatStringsSep ", " profiles.${name}.servers}"
          ${optionalString (profiles.${name}.description != "") ''
            echo "    ${profiles.${name}.description}"
          ''}
        '') profileNames}
        echo "Not natively registered for any client by default (aiAgents.mcpServers"
        echo "targets = [ ]) -- reachable only via one of the profiles above:"
        echo "  ${lib.concatStringsSep ", " profileOnlyServers}"
        echo
        echo "Reference a profile's binary from a repo's own project-native MCP config to"
        echo "opt in -- run 'mcp-profile-onboard <profile> [repo-dir]' to do this without"
        echo "committing your personal profile choice into that repo (see its own --help/output"
        echo "for the per-client mechanism), or by hand, e.g.:"
        echo '  .cursor/mcp.json: { "mcpServers": { "nix-dotfiles": { "command": "mcp-profile-nix-dotfiles" } } }'
        echo '  .opencode/opencode.json: { "mcp": { "servers": { "mcp-profile-nix-dotfiles": { "type": "local", "command": ["mcp-profile-nix-dotfiles"] } } } }'
        echo '  .pi/mcp.json: { "mcpServers": { "mcp-profile-nix-dotfiles": { "command": "mcp-profile-nix-dotfiles" } } }'
        echo
        echo "OAuth note: the profile proxy cannot log in to an OAuth HTTP server, so onboarding"
        echo "writes direct HTTP entries for Codex, Claude Code and Cursor, and skips Vibe,"
        echo "OpenCode and Pi. Example:"
        echo "  mcp-profile-onboard atlassian <repo>"
        echo "  codex mcp login atlassian   # Claude Code: /mcp, Cursor: MCP settings"
      '')

      # Wires a profile into a target repo's own project-native MCP config
      # *without* ever putting your personal profile choice in a commit or the
      # shared .gitignore -- the two are genuinely different concerns from
      # "is this server useful to the whole team" (that's the `targets`/
      # `mcpProfiles.<name>.servers` schema above, still an explicit,
      # reviewed, committed decision when that's what's wanted). Per client:
      #   - Claude Code has a real private-per-project scope built in
      #     (`claude mcp add`'s default `local` scope, stored in ~/.claude.json
      #     keyed by this repo's path) -- zero repo footprint, nothing to hide.
      #   - Cursor/Codex/Vibe/OpenCode/pi have no such scope: their project config
      #     (.cursor/mcp.json, .codex/config.toml, .vibe/config.toml,
      #     .opencode/opencode.json, .pi/mcp.json) is either
      #     absent (write it, then list it in .git/info/exclude -- a per-clone
      #     ignore list that lives inside .git/ itself, never touches the
      #     shared .gitignore, invisible to `git status`/diffs/PRs) or already
      #     tracked/shared. Tracked config is team-owned: refuse private
      #     mutation instead of hiding it with `--skip-worktree`, because
      #     checkout/rebase may still need to update that path.
      (pkgs.writeShellScriptBin "mcp-profile-onboard" ''
        set -euo pipefail

        known_profiles="${lib.concatStringsSep " " profileNames}"
        skip_claude=0

        while [ "$#" -gt 0 ]; do
          case "$1" in
            --skip-claude)
              skip_claude=1
              shift
              ;;
            --help|-h)
              echo "Usage: mcp-profile-onboard [--skip-claude] <profile> [repo-dir]" >&2
              echo "Known profiles: $known_profiles" >&2
              exit 0
              ;;
            --)
              shift
              break
              ;;
            -*)
              echo "Unknown option: $1" >&2
              echo "Usage: mcp-profile-onboard [--skip-claude] <profile> [repo-dir]" >&2
              exit 1
              ;;
            *)
              break
              ;;
          esac
        done

        profile="''${1:-}"
        repo_dir="''${2:-.}"

        if [ -z "$profile" ]; then
          echo "Usage: mcp-profile-onboard [--skip-claude] <profile> [repo-dir]" >&2
          echo "Known profiles: $known_profiles" >&2
          exit 1
        fi
        case " $known_profiles " in
          *" $profile "*) ;;
          *)
            echo "Unknown profile '$profile'. Known profiles: $known_profiles" >&2
            exit 1
            ;;
        esac

        binary="mcp-profile-$profile"
        ${directJsonLookup}
        # True when $profile goes through the proxy binary rather than direct HTTP entries.
        has_proxy_entry() { [ "$direct_json" = '{}' ]; }
        if has_proxy_entry && ! command -v "$binary" >/dev/null 2>&1; then
          echo "$binary not on PATH -- run 'home-manager switch' first." >&2
          exit 1
        fi

        cd "$repo_dir"
        root="$(git rev-parse --show-toplevel 2>/dev/null)" || {
          echo "$(pwd) is not inside a git repo -- this needs git for the untracked-locally" >&2
          echo "mechanism (.git/info/exclude / --skip-worktree) below." >&2
          exit 1
        }
        cd "$root"

        entry_name="$binary"

        echo "==> Onboarding '$profile' ($binary) into $root -- kept private to this clone,"
        echo "    never committed, never touches the shared .gitignore"
        echo
        failed=0

        if [ "$skip_claude" -eq 1 ]; then
          echo "-- Claude Code --"
          echo "   skipped (--skip-claude)"
          echo
        elif command -v claude >/dev/null 2>&1; then
          echo "-- Claude Code (local scope: private, ~/.claude.json, zero repo footprint) --"
          # Returns non-zero unless the entry is registered afterwards.
          claude_add() {
            local claude_err claude_status=0
            claude_err="$(mktemp)"
            ${pkgs.coreutils}/bin/timeout 15s claude mcp add "$@" \
              >"$claude_err" 2>&1 < /dev/null || claude_status=$?

            if [ "$claude_status" -eq 0 ]; then
              echo "   added"
            elif [ "$claude_status" -eq 124 ]; then
              echo "   warning: 'claude mcp add' timed out after 15s; rerun this repo manually or use --skip-claude in batch mode" >&2
            elif grep -qi "already exists" "$claude_err"; then
              echo "   already registered"
              claude_status=0
            else
              echo "   warning: 'claude mcp add' failed:" >&2
              cat "$claude_err" >&2
            fi
            rm -f "$claude_err"
            return "$claude_status"
          }

          if has_proxy_entry; then
            claude_add --transport stdio "$entry_name" -- "$binary" || true
          else
            claude_direct_ok=1
            while IFS=$'\t' read -r server_name server_url; do
              echo "   $server_name (direct HTTP)"
              claude_add --transport http "$server_name" "$server_url" || claude_direct_ok=0
            done < <(${pkgs.jq}/bin/jq -r 'to_entries[] | [.key, .value.url] | @tsv' <<< "$direct_json")

            # The proxy entry cannot log in to these servers. Drop it once its direct
            # replacement is registered.
            if [ "$claude_direct_ok" -eq 1 ]; then
              claude_err="$(mktemp)"
              if ${pkgs.coreutils}/bin/timeout 15s claude mcp remove --scope local "$entry_name" \
                >"$claude_err" 2>&1 < /dev/null; then
                echo "   removed the $entry_name proxy entry"
              elif ! grep -qiE "no mcp server (named|found)" "$claude_err"; then
                echo "   warning: could not remove the $entry_name proxy entry:" >&2
                cat "$claude_err" >&2
              fi
              rm -f "$claude_err"
            fi
            echo "   Run /mcp in Claude Code from this repo to log in."
          fi
          echo
        fi

        keep_private() {
          rel="$1"
          if git ls-files --error-unmatch "$rel" >/dev/null 2>&1; then
            echo "   $rel is tracked by the team -- refusing private mutation." >&2
            echo "   Commit MCP changes there only when the team should share them." >&2
            echo "   For personal setup, untrack and ignore $rel first; do not use --skip-worktree." >&2
            return 1
          else
            mkdir -p .git/info
            if ! grep -qxF "$rel" .git/info/exclude 2>/dev/null; then
              echo "$rel" >> .git/info/exclude
            fi
            echo "   $rel added to .git/info/exclude -- untracked, local-only, invisible to"
            echo "   'git status'/diffs/PRs (undo: remove that line, then 'rm $rel')"
          fi
        }

        # Shared by the JSON project configs below (Cursor, OpenCode, pi): refuse a file
        # that is not plain JSON, then set the entry with jq and replace atomically. Extra
        # arguments go to jq. Like keep_private, it says what it did instead of failing the run.
        set_json_entry() {
          local file="$1" filter="$2" tmp
          shift 2
          if ! ${pkgs.jq}/bin/jq empty "$file" >/dev/null 2>&1; then
            echo "   $file is not plain JSON (comments are not accepted here); add the entry by hand." >&2
            return 1
          fi
          tmp="$(mktemp)"
          if ${pkgs.jq}/bin/jq --arg key "$entry_name" --arg cmd "$binary" "$@" "$filter" "$file" > "$tmp"; then
            mv "$tmp" "$file"
          else
            rm -f "$tmp"
            echo "   could not update $file; add the entry by hand." >&2
            return 1
          fi
        }

        echo "-- Cursor --"
        if keep_private ".cursor/mcp.json"; then
          mkdir -p .cursor
          [ -f .cursor/mcp.json ] || echo '{}' > .cursor/mcp.json
          if has_proxy_entry; then
            set_json_entry .cursor/mcp.json '.mcpServers[$key] = {"command": $cmd}' || true
          elif set_json_entry .cursor/mcp.json 'del(.mcpServers[$key]) | .mcpServers += $direct' \
            --argjson direct "$direct_json"; then
            echo "   Cursor uses direct HTTP MCP entries for this profile; log in from its MCP settings."
          fi
        else
          failed=1
        fi
        echo

        echo "-- Codex --"
        if keep_private ".codex/config.toml"; then
          mkdir -p .codex
          ${onboardPython}/bin/python3 ${onboardCodexScript} .codex/config.toml "$entry_name" "$binary" "$direct_json"
          if ! has_proxy_entry; then
            echo "   Codex uses direct HTTP MCP entries for this profile so native OAuth works."
            echo "   Run 'codex mcp login atlassian' from this repo, then start a new Codex session."
          fi
        else
          failed=1
        fi
        echo

        # Vibe, OpenCode and Pi only take the proxy entry. Says so and succeeds when
        # this profile has none.
        skip_without_proxy() {
          has_proxy_entry && return 1
          echo "   skipped: '$profile' needs an OAuth login, which the profile proxy cannot do"
        }

        echo "-- Vibe --"
        if skip_without_proxy; then
          true
        elif keep_private ".vibe/config.toml"; then
          mkdir -p .vibe
          ${onboardPython}/bin/python3 ${onboardVibeScript} .vibe/config.toml "$entry_name" "$binary"
        else
          failed=1
        fi
        echo

        echo "-- OpenCode --"
        if skip_without_proxy; then
          true
        elif keep_private ".opencode/opencode.json"; then
          if ! command -v opencode >/dev/null 2>&1; then
            echo "   skipped: opencode is not on PATH"
          else
            # `mcp.servers.<name>` is the OpenCode 2 layout (opencode.ai/docs/mcp-servers
            # #config); v1 reads a different shape and cannot be given this entry.
            case "$(opencode --version 2>/dev/null)" in
              *v2.*|*v[3-9].*|*v[1-9][0-9].*)
                mkdir -p .opencode
                [ -f .opencode/opencode.json ] || echo '{}' > .opencode/opencode.json
                if set_json_entry .opencode/opencode.json \
                  '.mcp.servers[$key] = {"type": "local", "command": [$cmd]}'; then
                  echo "   added to .opencode/opencode.json (OpenCode 2 layout)"
                fi
                ;;
              *)
                echo "   skipped: this entry needs OpenCode 2 or newer"
                ;;
            esac
          fi
        else
          failed=1
        fi
        echo

        echo "-- Pi --"
        if skip_without_proxy; then
          true
        elif keep_private ".pi/mcp.json"; then
          mkdir -p .pi
          [ -f .pi/mcp.json ] || echo '{}' > .pi/mcp.json
          if set_json_entry .pi/mcp.json '.mcpServers[$key] = {"command": $cmd}'; then
            echo "   added to .pi/mcp.json (pi loads it once the project is trusted: /trust)"
          fi
        else
          failed=1
        fi
        echo

        if [ "$failed" -ne 0 ]; then
          echo "Done with skipped tracked client configs. Resolve those as team-owned config or untrack them before personal onboarding." >&2
          exit 1
        fi

        echo "Done. 'git status' in $root should show nothing new from this."
      '')

      (pkgs.writeShellScriptBin "mcp-profile-onboard-many" ''
        set -euo pipefail

        skip_claude=0
        known_profiles="${lib.concatStringsSep " " profileNames}"

        while [ "$#" -gt 0 ]; do
          case "$1" in
            --skip-claude)
              skip_claude=1
              shift
              ;;
            --help|-h)
              echo "Usage: mcp-profile-onboard-many [--skip-claude] <profile> <root-dir>" >&2
              echo "Known profiles: $known_profiles" >&2
              exit 0
              ;;
            --)
              shift
              break
              ;;
            -*)
              echo "Unknown option: $1" >&2
              echo "Usage: mcp-profile-onboard-many [--skip-claude] <profile> <root-dir>" >&2
              exit 1
              ;;
            *)
              break
              ;;
          esac
        done

        profile="''${1:-}"
        root_dir="''${2:-.}"

        if [ -z "$profile" ] || [ -z "$root_dir" ]; then
          echo "Usage: mcp-profile-onboard-many [--skip-claude] <profile> <root-dir>" >&2
          echo "Known profiles: $known_profiles" >&2
          exit 1
        fi

        case " $known_profiles " in
          *" $profile "*) ;;
          *)
            echo "Unknown profile '$profile'. Known profiles: $known_profiles" >&2
            exit 1
            ;;
        esac

        root_dir="$(${pkgs.coreutils}/bin/realpath "$root_dir")"

        total=0
        ok=0
        failed=0

        while IFS= read -r -d "" gitdir; do
          repo="''${gitdir%/.git}"
          total=$((total + 1))
          echo "==> $repo"
          if [ "$skip_claude" -eq 1 ]; then
            if mcp-profile-onboard --skip-claude "$profile" "$repo" < /dev/null; then
              ok=$((ok + 1))
            else
              failed=$((failed + 1))
              echo "FAILED: $repo" >&2
            fi
          elif mcp-profile-onboard "$profile" "$repo" < /dev/null; then
            ok=$((ok + 1))
          else
            failed=$((failed + 1))
            echo "FAILED: $repo" >&2
          fi
          echo
        done < <(${pkgs.findutils}/bin/find "$root_dir" -name .git -type d -prune -print0)

        echo "Done. repos=$total ok=$ok failed=$failed"
      '')

      (pkgs.writeShellScriptBin "mcp-profile-offboard-codex" ''
        set -euo pipefail

        known_profiles="${lib.concatStringsSep " " profileNames}"
        profile="''${1:-}"
        repo_dir="''${2:-.}"

        if [ -z "$profile" ]; then
          echo "Usage: mcp-profile-offboard-codex <profile> [repo-dir]" >&2
          echo "Known profiles: $known_profiles" >&2
          exit 1
        fi
        case " $known_profiles " in
          *" $profile "*) ;;
          *)
            echo "Unknown profile '$profile'. Known profiles: $known_profiles" >&2
            exit 1
            ;;
        esac

        binary="mcp-profile-$profile"
        entry_name="$binary"
        ${directJsonLookup}

        cd "$repo_dir"
        root="$(git rev-parse --show-toplevel 2>/dev/null)" || {
          echo "$(pwd) is not inside a git repo." >&2
          exit 1
        }
        cd "$root"

        config_rel=".codex/config.toml"
        config_path="$root/$config_rel"
        tracked_mode="untracked"
        if git ls-files --error-unmatch "$config_rel" >/dev/null 2>&1; then
          tracked_mode="tracked"
        fi

        status="$(${onboardPython}/bin/python3 ${offboardCodexScript} "$config_path" "$entry_name" "$tracked_mode" "$direct_json")"

        case "$status" in
          missing)
            echo "No $config_rel in $root"
            ;;
          updated)
            echo "Removed $entry_name from $config_rel in $root"
            ;;
          unchanged)
            echo "$entry_name not present in $config_rel in $root"
            ;;
          deleted)
            echo "Removed $entry_name and deleted empty $config_rel in $root"
            ;;
          empty)
            echo "$config_rel already empty in $root"
            ;;
          restore-tracked)
            if git show "HEAD:$config_rel" > "$config_path" 2>/dev/null; then
              echo "Restored tracked $config_rel in $root to committed HEAD version after removing $entry_name"
            else
              echo "Failed to restore tracked $config_rel from HEAD in $root" >&2
              exit 1
            fi
            ;;
          *)
            echo "Unexpected status '$status' from codex offboard helper" >&2
            exit 1
            ;;
        esac

        if git ls-files --error-unmatch "$config_rel" >/dev/null 2>&1; then
          git update-index --no-skip-worktree "$config_rel" >/dev/null 2>&1 || true
        else
          if [ ! -e "$config_rel" ] && [ -f .git/info/exclude ]; then
            tmp="$(mktemp)"
            ${pkgs.gnugrep}/bin/grep -vxF "$config_rel" .git/info/exclude > "$tmp" || true
            mv "$tmp" .git/info/exclude
          fi
        fi
      '')

      (pkgs.writeShellScriptBin "mcp-profile-offboard-codex-many" ''
        set -euo pipefail

        known_profiles="${lib.concatStringsSep " " profileNames}"
        profile="''${1:-}"
        root_dir="''${2:-.}"

        if [ -z "$profile" ] || [ -z "$root_dir" ]; then
          echo "Usage: mcp-profile-offboard-codex-many <profile> <root-dir>" >&2
          echo "Known profiles: $known_profiles" >&2
          exit 1
        fi

        root_dir="$(${pkgs.coreutils}/bin/realpath "$root_dir")"

        while IFS= read -r -d "" gitdir; do
          repo="''${gitdir%/.git}"
          mcp-profile-offboard-codex "$profile" "$repo"
        done < <(${pkgs.findutils}/bin/find "$root_dir" -name .git -type d -prune -print0)
      '')
    ];
}
