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

  # Codex and Vibe have no per-source skip flag, so point the client's home
  # env var at a scratch directory holding a symlink to every entry of the
  # real home except the files this repo writes. Symlinks, not a copy:
  # ~/.codex holds many GB of sessions, and whatever the client writes in
  # place or under a linked directory (sessions, history, sqlite stores)
  # lands in the real home. A file the client replaces by rename stays in
  # the scratch directory and is discarded on exit.
  mkHomeOverlayBreakglass = { name, clientPath, homeDir, homeEnvVar, managedFiles }:
    pkgs.writeShellScriptBin name ''
      set -euo pipefail
      shopt -s nullglob dotglob
      tmp="$(mktemp -d)"
      trap 'rm -rf "$tmp"' EXIT
      for entry in ${lib.escapeShellArg homeDir}/*; do
        case "''${entry##*/}" in
          ${lib.concatMapStringsSep "|" lib.escapeShellArg managedFiles}) continue ;;
        esac
        ln -s "$entry" "$tmp/"
      done
      ${homeEnvVar}="$tmp" ${lib.escapeShellArg clientPath} "$@"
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
        exec "${perUserSystemProfileBin}/claude" \
          --setting-sources "" \
          --strict-mcp-config \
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
    ];
}
