{ config, flake, lib, osConfig ? { }, pkgs, ... }:
let
  cfg = config.caveman;
  aiSources = import ../../../flake/ai-agent-sources.nix { inherit flake; };
  cavemanSrc = aiSources.skills.caveman;
  aiAgentsLib = import ../../../hosts/shared/ai-agents-lib.nix { inherit lib pkgs; };
  runOnChange = import ../../lib/run-on-change.nix { inherit lib; };
  aiCfg = if osConfig ? aiAgents then osConfig.aiAgents else null;
  claudeConfigDirs = aiAgentsLib.claudeConfigDirsFor aiCfg;
  catalogEnabled = aiCfg != null && aiCfg.enable && aiCfg.catalog.enable;
  enabledTargets =
    if catalogEnabled then
      builtins.filter (target: aiCfg.targets.${target}.enable) aiAgentsLib.clientTargets
    else
      [ ];
  cavemanCatalogSkills =
    if catalogEnabled then
      lib.filterAttrs (_: skill: skill.owner == "caveman" && skill.managed) aiCfg.catalog.skills
    else
      { };
  cavemanSkillStatus = lib.concatMapStringsSep "\n"
    (skill:
      lib.concatMapStringsSep "\n"
        (path: ''
          skill_path="$HOME/${path}/SKILL.md"
          if [ -f "$skill_path" ]; then
            echo "  ok      $skill_path"
          else
            echo "  missing $skill_path"
          fi
        '')
        (aiAgentsLib.renderedSkillPathsFor claudeConfigDirs enabledTargets skill cavemanCatalogSkills.${skill}))
    (builtins.attrNames cavemanCatalogSkills);
  # Home Manager's activation script hardcodes a minimal PATH for its entire run that
  # never includes nix-darwin's per-user system profile directory, where `claude`
  # actually lives -- confirmed directly (a real `darwin-rebuild switch` run showed this
  # step produce zero output, meaning `command -v claude` failed silently here every
  # time). Same fix already established for launchd-facing scripts elsewhere
  # (ollama.nix/headroom.nix's `launchdPath`).
  perUserSystemProfileBin = "/etc/profiles/per-user/${config.home.username}/bin";
  nodePackage = pkgs.nodejs_24;
  node = "${nodePackage}/bin/node";
  claudeHookNode = "${perUserSystemProfileBin}/node";
  installer = "${cavemanSrc}/installer/install.js";
  # Hooks-only installer: copies the pinned hook scripts and wires settings.json
  # without touching Claude Code plugins. The unified installer above always
  # installs the marketplace plugin, which runs its own copy of the same hooks.
  hooksInstaller = "${cavemanSrc}/src/hooks/install.sh";
  repairClaudeHookNode = pkgs.writeShellScript "caveman-repair-claude-hook-node" ''
    set -euo pipefail

    settings="''${1:-$HOME/.claude/settings.json}"
    hook_node="''${2:-${claudeHookNode}}"

    if [ ! -f "$settings" ]; then
      exit 0
    fi

    exec ${node} - "$settings" "$hook_node" <<'JS'
    const fs = require("fs");
    const path = require("path");

    const settingsPath = process.argv[2];
    const hookNode = process.argv[3];
    const managed = new Set(["caveman-activate.js", "caveman-mode-tracker.js", "caveman-stats.js"]);

    function tokenize(command) {
      const out = [];
      let token = "";
      let quote = null;
      for (let i = 0; i < command.length; i++) {
        const c = command[i];
        if (quote) {
          if (c === quote) quote = null;
          else token += c;
          continue;
        }
        if (c === "\"" || c === "'") {
          quote = c;
          continue;
        }
        if (/\s/.test(c)) {
          if (token) {
            out.push(token);
            token = "";
          }
          continue;
        }
        token += c;
      }
      if (token) out.push(token);
      return out;
    }

    function shellQuote(value) {
      return "\"" + String(value).replace(/\\/g, "\\\\").replace(/"/g, "\\\"") + "\"";
    }

    let settings;
    try {
      settings = JSON.parse(fs.readFileSync(settingsPath, "utf8"));
    } catch (error) {
      console.error("Warning: " + settingsPath + " is not valid JSON; skipping caveman hook node repair: " + error.message);
      process.exit(0);
    }

    let changed = false;
    const hooks = settings && settings.hooks;
    if (hooks && typeof hooks === "object") {
      for (const event of Object.keys(hooks)) {
        if (!Array.isArray(hooks[event])) continue;
        for (const entry of hooks[event]) {
          if (!entry || !Array.isArray(entry.hooks)) continue;
          for (const hook of entry.hooks) {
            if (!hook || typeof hook.command !== "string") continue;
            const tokens = tokenize(hook.command);
            const at = tokens.findIndex((part) => managed.has(path.basename(part)));
            if (at < 0) continue;
            // Keep flags after the script (--subagent, --record): they pick the hook's mode.
            const next = [shellQuote(hookNode), shellQuote(tokens[at]), ...tokens.slice(at + 1).map(shellQuote)].join(" ");
            if (hook.command !== next) {
              hook.command = next;
              changed = true;
            }
          }
        }
      }
    }

    if (!changed) process.exit(0);

    const dir = path.dirname(settingsPath);
    const tmp = path.join(dir, "." + path.basename(settingsPath) + "." + process.pid + ".tmp");
    const mode = fs.statSync(settingsPath).mode & 0o777;
    fs.writeFileSync(tmp, JSON.stringify(settings, null, 2) + "\n", { mode });
    fs.renameSync(tmp, settingsPath);
    JS
  '';

  # Single point of truth: the pinned `caveman` flake input's own SKILL.md is
  # embedded verbatim (not hand-paraphrased), so bumping the flake input is
  # the only thing ever needed to keep this in sync -- no separate prose to
  # drift out of date. The only thing we add on top is a short preamble,
  # since skill-based activation still needs *something* to trigger it
  # without the user typing a trigger phrase; the file's own content (it
  # already documents "Default: full" / "ACTIVE EVERY RESPONSE") does the
  # rest. Codex, Vibe, OpenCode and pi read this from their global AGENTS.md;
  # Claude Code reads the equivalent from CLAUDE.md. None of these mutate
  # app-owned settings/MCP state, so -- unlike the Claude plugin/hook install
  # below -- they're safe to enable unconditionally.
  cavemanSkillFile = cavemanSrc + "/skills/caveman/SKILL.md";
  cavemanDefaultInstructions = ''
    This skill activates by default at the start of every session -- no trigger
    phrase needed. What follows is the pinned caveman skill definition itself,
    verbatim from ${cavemanSkillFile}, which governs style, intensity, and when
    to drop it for the rest of the session.

    ${builtins.readFile cavemanSkillFile}
  '';
  # One block per Claude Code config directory (aiAgents.targets.claude.configDirs).
  # Each runs in a subshell with CLAUDE_CONFIG_DIR pointing at its directory; the
  # upstream installer and `claude plugin` both honor it.
  cavemanClaudeHooksFor = dir:
    let
      claudeDir = "$HOME/${dir}";
      markerName =
        if dir == ".claude" then "caveman-claude-hooks"
        else "caveman-claude-hooks-${aiAgentsLib.claudeWrapperName dir}";
    in
    ''
      (
        ${aiAgentsLib.claudeConfigDirEnv dir}
        ${if cfg.claudeHooks.enable then ''
          # Runs only when the pinned source or an installed hook file changed, or
          # the check fails: the hooks or their settings.json registration are
          # missing, or the marketplace plugin or marketplace is back. Each `claude`
          # call costs seconds.
          ${runOnChange {
            name = markerName;
            # Content of the installed hook files: an edited or deleted file re-runs
            # the --force install.
            runtimeKey = ''cat "${claudeDir}"/hooks/caveman-* "${claudeDir}"/hooks/cavecrew-* | ${pkgs.coreutils}/bin/sha256sum'';
            check = ''[ -f "${claudeDir}/hooks/caveman-activate.js" ] && grep -qs caveman-activate "${claudeDir}/settings.json" && ! grep -qs '"caveman@caveman"' "${claudeDir}/plugins/installed_plugins.json" && ! grep -qs '"caveman"' "${claudeDir}/plugins/known_marketplaces.json"'';
            script = ''
              # The marketplace plugin tracks upstream outside the flake pin and wires the same
              # hooks as the standalone install, so keeping both fires each hook twice. Remove
              # it; both commands fail harmlessly once it is gone.
              claude plugin uninstall caveman@caveman --yes >/dev/null 2>&1 || true
              claude plugin marketplace remove caveman >/dev/null 2>&1 || true
              # Hook files are copied from the read-only Nix store and inherit that mode, so
              # make them writable first or the next run fails with "EACCES: permission
              # denied" (confirmed directly). --force re-copies them from the pinned source.
              chmod -R u+w "${claudeDir}/hooks" 2>/dev/null || true
              ${pkgs.bash}/bin/bash ${hooksInstaller} --force || true
            '';
          }}
          # Hook commands use whatever `node` is first on PATH. If that is Homebrew's node,
          # the command pins a versioned Cellar path that breaks on the next brew upgrade.
          # Keep Claude settings mutable, but declaratively normalize only our managed hook
          # commands to the stable Nix profile node path after every switch.
          ${repairClaudeHookNode} "${claudeDir}/settings.json" ${lib.escapeShellArg claudeHookNode} \
            || echo "Warning: failed to normalize caveman Claude hook node path in ${claudeDir}" >&2
        '' else ''
          ${node} ${installer} --uninstall --non-interactive || true
        ''}
      )
    '';

in
{
  options.caveman.claudeHooks.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = ''
      Install caveman's SessionStart/SubagentStart/UserPromptSubmit/SessionEnd hooks +
      statusline badge from the pinned flake input (upstream's hooks-only
      `src/hooks/install.sh`), and remove the marketplace plugin, which would run
      its own unpinned copy of the same hooks and fire every event twice.
      Self-cleaning: this activation script always runs, and disabling this runs
      the installer's own `--uninstall`, which removes exactly its own settings.json
      entries and hook files (confirmed it preserves unrelated hooks -- e.g. an IDE's
      own installer, or rtk's -- untouched).
    '';
  };

  # Every agent reads the same global instructions, so Claude Code gets the
  # ruleset here as well as from the SessionStart hook.
  config.agentInstructions.text = lib.mkBefore cavemanDefaultInstructions;

  config.home.activation.cavemanClaudeHooks = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    PATH="${perUserSystemProfileBin}:$PATH"
    if command -v claude >/dev/null 2>&1; then
      ${lib.concatMapStrings cavemanClaudeHooksFor claudeConfigDirs}
    fi
  '';

  config.home.packages = [
    nodePackage

    (pkgs.writeShellScriptBin "caveman-status" ''
      set -euo pipefail

      echo "Caveman source: ${cavemanSrc}"
      echo "Claude hook node: ${claudeHookNode}"
      echo "User-level skills (auto-discovered, no manifest needed):"
      echo "  Codex, Vibe, OpenCode and pi follow the Agent Skills spec and read ~/.agents/skills/"
      echo "  Cursor also scans ~/.cursor/skills/ (cursor.com/docs/skills) -- catalog renders both"
      echo "  Source of truth: aiAgents.catalog.skills (owner=caveman)"
      ${cavemanSkillStatus}
      echo
      legacy_path="$HOME/.codex/skills/caveman/SKILL.md"
      if [ -e "$legacy_path" ]; then
        echo "Legacy path still exists: $legacy_path"
        echo "Current Codex user skills are loaded from ~/.agents/skills."
        echo
      fi
      echo
      echo "Full-intensity caveman style is ON BY DEFAULT for every client with a global"
      echo "instructions file (Codex, Vibe, OpenCode, pi and Claude Code) -- each reads it"
      echo "from its own global instructions file, which links to the one shared file"
      echo "(the pinned SKILL.md embedded verbatim as ~/.agents/AGENTS.md, single source of"
      echo "truth, not a hand-copied paraphrase):"
      for f in ${lib.concatMapStringsSep " " (p: "\"$HOME/${p}\"") (lib.concatLists (builtins.attrValues (aiAgentsLib.instructionFilesFor claudeConfigDirs)))}; do
        if [ -f "$f" ]; then
          echo "  ok      $f"
        else
          echo "  missing $f"
        fi
      done
      echo "Source: ${cavemanSkillFile}"
      echo "Say 'stop caveman' or 'normal mode' to turn it off for the rest of a session; it"
      echo "resumes next session (it's a default, not a one-time toggle). Switch intensity with"
      echo "the skill invoked by name ('/caveman lite|full|ultra' in Codex/Vibe, '/skill:caveman'"
      echo "in pi, '@caveman' in OpenCode) or by asking in plain language."
      echo
      echo "Cursor has no global-rules file Nix can manage (User Rules are GUI-only, not exported"
      echo "to disk -- see cursor.com/help/customization/rules), so the skill above is *available*"
      echo "in Cursor (invoke with '/caveman' or a matching request) but not forced on-by-default"
      echo "the way it is for the other clients. To force it in Cursor too: Cursor Settings > Rules >"
      echo "User Rules, and paste a short pointer at the skill (one-time manual step, per-machine)."
      echo
      echo "Claude hooks + statusline come from the pinned source (caveman.claudeHooks.enable,"
      echo "default true): src/hooks/install.sh, re-run by a switch when the source or an"
      echo "installed hook file changed. A switch also removes the marketplace plugin, because it"
      echo "runs a second, unpinned copy of the same hooks. Setting the option false and"
      echo "rebuilding runs the real '--uninstall'."
      echo
      for claude_settings in ${lib.concatMapStringsSep " " (dir: ''"$HOME/${dir}/settings.json"'') claudeConfigDirs}; do
      echo "Claude hook wiring in $claude_settings (each caveman event should appear exactly once):"
      ${node} - "$claude_settings" <<'JS'
      const fs = require("fs");
      let settings = {};
      try { settings = JSON.parse(fs.readFileSync(process.argv[2], "utf8")); } catch (_) {}
      const counts = {};
      for (const [event, entries] of Object.entries(settings.hooks || {})) {
        for (const entry of entries || []) {
          for (const hook of entry.hooks || []) {
            if (/caveman-(activate|mode-tracker|stats)\.js/.test(hook.command || "")) {
              counts[event] = (counts[event] || 0) + 1;
            }
          }
        }
      }
      for (const event of ["SessionStart", "SubagentStart", "UserPromptSubmit", "SessionEnd"]) {
        const n = counts[event] || 0;
        console.log("  " + (n === 1 ? "ok      " : n === 0 ? "missing " : "DUPLICATE") + " " + event + " (" + n + ")");
      }
      const plugin = (settings.enabledPlugins || {})["caveman@caveman"];
      if (plugin !== undefined) console.log("  DUPLICATE plugin caveman@caveman still enabled in settings.json (plugin runs its own hooks)");
      JS
      done
    '')

    (pkgs.writeShellScriptBin "caveman-upstream-dry-run" ''
      set -euo pipefail

      exec ${node} ${installer} --dry-run --minimal --no-mcp-shrink "$@"
    '')
  ];
}
