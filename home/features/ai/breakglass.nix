{ config, lib, osConfig ? { }, pkgs, ... }:

let
  aiCfg = if osConfig ? aiAgents then osConfig.aiAgents else null;
  aiEnabled = aiCfg != null && aiCfg.enable;

  claudeEnabled = aiEnabled && aiCfg.targets.claude.enable;
  codexEnabled = aiEnabled && aiCfg.targets.codex.enable;
  vibeEnabled = aiEnabled && aiCfg.targets.vibe.enable;

  # Same fix as rtk.nix/caveman.nix's perUserSystemProfileBin: Home Manager's
  # own activation PATH is a hardcoded minimal set that never includes the
  # per-user system profile directory. These scripts call the real binaries
  # by absolute path so they still resolve to the actual client even if
  # something else in this repo's AI setup (PATH ordering included) is the
  # thing currently broken.
  perUserSystemProfileBin = "/etc/profiles/per-user/${config.home.username}/bin";
in
{
  home.packages =
    lib.optionals claudeEnabled [
      (pkgs.writeShellScriptBin "claude-breakglass" ''
        set -euo pipefail
        # Claude Code's own escape hatch: --setting-sources set to an empty
        # value skips user, project, and local settings entirely (so a broken
        # ~/.claude/settings.json is never read), --strict-mcp-config with no
        # --mcp-config loads zero MCP servers, and --bare additionally skips
        # hooks, plugins, LSP, auto-memory, and CLAUDE.md discovery.
        # ~/.claude/.credentials.json is not a "setting source" and is never
        # touched by any of these flags, so login stays intact.
        exec "${perUserSystemProfileBin}/claude" \
          --setting-sources "" \
          --strict-mcp-config \
          --bare \
          "$@"
      '')
    ]
    ++ lib.optionals codexEnabled [
      (pkgs.writeShellScriptBin "codex-breakglass" ''
        set -euo pipefail
        # Codex has no per-source skip flag, so point CODEX_HOME at a scratch
        # copy of the real directory with only the two files this repo
        # manages (config.toml, hooks.json) removed. auth.json, the session
        # sqlite stores, and everything else Codex owns stay intact.
        tmp="$(mktemp -d)"
        trap 'rm -rf "$tmp"' EXIT
        cp -a "$HOME/.codex/." "$tmp/" 2>/dev/null || true
        rm -f "$tmp/config.toml" "$tmp/hooks.json"
        CODEX_HOME="$tmp" "${perUserSystemProfileBin}/codex" "$@"
      '')
    ]
    ++ lib.optionals vibeEnabled [
      (pkgs.writeShellScriptBin "vibe-breakglass" ''
        set -euo pipefail
        # Same approach as codex-breakglass: a scratch copy of ~/.vibe with
        # only this repo's two managed files removed. Vibe's API key lives in
        # ~/.vibe/.env or $MISTRAL_API_KEY, never in config.toml, so auth is
        # unaffected.
        tmp="$(mktemp -d)"
        trap 'rm -rf "$tmp"' EXIT
        cp -a "$HOME/.vibe/." "$tmp/" 2>/dev/null || true
        rm -f "$tmp/config.toml" "$tmp/.nix-managed-mcp-servers.json"
        VIBE_HOME="$tmp" "${perUserSystemProfileBin}/vibe" "$@"
      '')
    ];
}
