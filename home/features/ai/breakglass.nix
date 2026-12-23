{ config, lib, osConfig ? { }, pkgs, ... }:

let
  aiCfg = if osConfig ? aiAgents then osConfig.aiAgents else null;
  aiEnabled = aiCfg != null && aiCfg.enable;

  claudeEnabled = aiEnabled && aiCfg.targets.claude.enable;
  codexEnabled = aiEnabled && aiCfg.targets.codex.enable;
  vibeEnabled = aiEnabled && aiCfg.targets.vibe.enable;
  piEnabled = aiEnabled && aiCfg.targets.pi.enable;
  opencodeEnabled = aiEnabled && aiCfg.targets.opencode.enable;

  # Same fix as rtk.nix/caveman.nix's perUserSystemProfileBin: Home Manager's
  # own activation PATH is a hardcoded minimal set that never includes the
  # per-user system profile directory. These scripts call the real binaries
  # by absolute path so they still resolve to the actual client even if
  # something else in this repo's AI setup (PATH ordering included) is the
  # thing currently broken.
  perUserSystemProfileBin = "/etc/profiles/per-user/${config.home.username}/bin";

  # Codex, Vibe, pi and OpenCode have no per-source skip flag, so point the client's
  # home env var at a scratch directory holding a symlink to every entry of the
  # real home except the files this repo writes. Symlinks, not a copy:
  # ~/.codex holds many GB of sessions, and whatever the client writes in
  # place or under a linked directory (sessions, history, sqlite stores)
  # lands in the real home. A file the client replaces by rename stays in
  # the scratch directory and is discarded on exit. `extraArgs` are fixed
  # client flags placed before the user's own arguments.
  mkHomeOverlayBreakglass = { name, clientPath, homeDir, homeEnvVar, managedFiles, extraArgs ? [ ] }:
    pkgs.writeShellScriptBin name ''
      set -euo pipefail
      shopt -s nullglob dotglob
      # Not the system temp directory: Codex 0.177 refuses to create its helper
      # binaries (apply_patch, the Linux sandbox helper) under /tmp and warns
      # on every start. Use the per-user runtime dir, or the cache dir on hosts
      # without one (macOS). The EXIT trap removes the scratch directory; after
      # a SIGKILL it stays behind, and only the runtime dir is cleared at logout.
      scratch_base="''${XDG_RUNTIME_DIR:-$HOME/.cache}"
      mkdir -p "$scratch_base"
      tmp="$(mktemp -d -p "$scratch_base")"
      trap 'rm -rf "$tmp"' EXIT
      for entry in ${lib.escapeShellArg homeDir}/*; do
        case "''${entry##*/}" in
          ${lib.concatMapStringsSep "|" lib.escapeShellArg managedFiles}) continue ;;
        esac
        ln -s "$entry" "$tmp/"
      done
      ${homeEnvVar}="$tmp" ${lib.escapeShellArg clientPath} ${lib.escapeShellArgs extraArgs} "$@"
    '';
in
{
  home.packages =
    lib.optionals claudeEnabled [
      (pkgs.writeShellScriptBin "claude-breakglass" ''
        set -euo pipefail
        # Claude Code's own escape hatch: --setting-sources set to an empty
        # value skips user, project, and local settings entirely (so a broken
        # ~/.claude/settings.json is never read), and --strict-mcp-config with
        # no --mcp-config loads zero MCP servers. Not --bare: it reads auth
        # only from ANTHROPIC_API_KEY or apiKeyHelper, never the OAuth login.
        #
        # --strict-mcp-config is left out when a managed MCP file is deployed
        # (aiAgents.claude.managedMcp.enable, hosts/shared/claude-code.nix): Claude
        # Code exits at startup rather than skip those servers
        # (code.claude.com/docs/en/managed-mcp). The wrapper says so instead of
        # starting a session that would close at once.
        strict=()
        managed_mcp=""
        for candidate in /etc/claude-code/managed-mcp.json "/Library/Application Support/ClaudeCode/managed-mcp.json"; do
          if [ -e "$candidate" ]; then
            managed_mcp="$candidate"
          fi
        done
        if [ -z "$managed_mcp" ]; then
          strict=(--strict-mcp-config)
        else
          echo "claude-breakglass: $managed_mcp is deployed and Claude Code exits at startup with --strict-mcp-config, so the managed MCP servers load in this run." >&2
        fi
        # "''${strict[@]+"''${strict[@]}"}" is the empty-array-safe expansion for
        # bash 3.2 (macOS) under set -u.
        exec "${perUserSystemProfileBin}/claude" \
          --setting-sources "" \
          "''${strict[@]+"''${strict[@]}"}" \
          "$@"
      '')
    ]
    # Bypasses only the user-level layer: /etc/codex/managed_config.toml and
    # /etc/codex/requirements.toml (with the hooks they register) still apply.
    ++ lib.optionals codexEnabled [
      (mkHomeOverlayBreakglass {
        name = "codex-breakglass";
        clientPath = "${perUserSystemProfileBin}/codex";
        homeDir = "${config.home.homeDirectory}/.codex";
        homeEnvVar = "CODEX_HOME";
        managedFiles = [ "config.toml" "hooks.json" ];
      })
    ]
    # Vibe's API key lives in ~/.vibe/.env or $MISTRAL_API_KEY, never in the
    # skipped files, so auth is unaffected. On Darwin, Vibe is a Homebrew
    # formula (modules/darwin/brew/default.nix), not a Nix package.
    ++ lib.optionals vibeEnabled [
      (mkHomeOverlayBreakglass {
        name = "vibe-breakglass";
        clientPath =
          if pkgs.stdenv.hostPlatform.isDarwin
          then "/opt/homebrew/bin/vibe"
          else "${perUserSystemProfileBin}/vibe";
        homeDir = "${config.home.homeDirectory}/.vibe";
        homeEnvVar = "VIBE_HOME";
        managedFiles = [ "config.toml" ".nix-managed-mcp-servers.json" "hooks.toml" ];
      })
    ]
    # pi relocates its whole agent directory through PI_CODING_AGENT_DIR (its
    # docs/environment-variables.md), the same home-overlay trick as Codex and Vibe
    # above. Skipping `extensions` drops the rtk hook layer (home/features/ai/rtk.nix)
    # and any extension of your own, the way codex-breakglass drops every hook in
    # ~/.codex/hooks.json; auth.json, settings.json and sessions stay linked, so
    # login and history carry over. The global instructions link stays too.
    ++ lib.optionals piEnabled [
      (mkHomeOverlayBreakglass {
        name = "pi-breakglass";
        clientPath = "${perUserSystemProfileBin}/pi";
        homeDir = "${config.home.homeDirectory}/.pi/agent";
        homeEnvVar = "PI_CODING_AGENT_DIR";
        managedFiles = [ "mcp.json" ".nix-managed-mcp-servers.json" "extensions" ];
      })
    ]
    # OpenCode's shared MCP servers are system-level (/etc/opencode, hosts/shared/
    # opencode.nix) and always apply -- the same limit codex-breakglass documents for
    # /etc/codex -- so this bypasses what the user layer holds here: every plugin under
    # ~/.config/opencode/plugins (rtk's and any of your own), like codex-breakglass drops
    # every hook in ~/.codex/hooks.json. `--standalone` is required, not cosmetic: OpenCode
    # v2's background service is a per-user singleton that keeps the config directory of
    # whichever shell first started it, so only a private server actually reads the
    # overlay directory (github.com/anomalyco/opencode/issues/58141). Your opencode.json,
    # the instructions link, auth and sessions are untouched.
    ++ lib.optionals opencodeEnabled [
      (mkHomeOverlayBreakglass {
        name = "opencode-breakglass";
        clientPath = "${perUserSystemProfileBin}/opencode";
        homeDir = "${config.home.homeDirectory}/.config/opencode";
        homeEnvVar = "OPENCODE_CONFIG_DIR";
        managedFiles = [ "plugins" ];
        extraArgs = [ "--standalone" ];
      })
    ];
}
