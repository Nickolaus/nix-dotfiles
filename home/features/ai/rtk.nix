{ config, lib, osConfig ? { }, pkgs, ... }:
let
  inherit (lib) escapeShellArg mkOption types;

  aiAgentsLib = import ../../../hosts/shared/ai-agents-lib.nix { inherit lib pkgs; };

  cfg = config.rtk;

  claudeConfigDirs = aiAgentsLib.claudeConfigDirsFor (osConfig.aiAgents or null);
  claudeSettingsFileFor = dir: "${config.home.homeDirectory}/${dir}/settings.json";
  cursorHooksFile = "${config.home.homeDirectory}/.cursor/hooks.json";
  rtkConfigDir =
    if pkgs.stdenv.hostPlatform.isDarwin then
      "${config.home.homeDirectory}/Library/Application Support/rtk"
    else
      "${config.xdg.configHome}/rtk";
  rtkConfigFile = "${rtkConfigDir}/config.toml";
  rtkHistoryDbFile = "${cfg.sharedStateDir}/history.db";
  rtkTeeDir = "${cfg.sharedStateDir}/tee";

  # Home Manager's activation script hardcodes a minimal PATH (coreutils/jq/etc. plus
  # whatever directory the default Nix profile's `nix-env` resolves to) for its entire
  # run -- confirmed directly that this never includes nix-darwin's per-user system
  # profile directory, which is where `claude` actually lives on this machine. Without
  # this, `command -v claude` fails silently in every activation script regardless of
  # DAG ordering, not just this one -- same fix already established for launchd-facing
  # scripts elsewhere (ollama.nix/headroom.nix's `launchdPath`).
  perUserSystemProfileBin = "/etc/profiles/per-user/${config.home.username}/bin";

  # This module's section of the shared global instructions
  # (agent-instructions.nix). Hand-written, not byte-copied from rtk's own
  # generated RTK.md/AGENTS.md templates, so this repo's content doesn't drift
  # out of sync with rtk's internal template format across version bumps.
  rtkInstructions = ''

      ## rtk (dev-tool output compression, stateless CLI, not an MCP server)

      `rtk` wraps common dev-tool subcommands (git, cargo, npm, pytest, docker, kubectl,
      and ~60 others) and filters/compresses their output before it reaches you,
      typically cutting 60-90% of the tokens those commands would otherwise cost. It
      opens no ports and runs no background process -- every invocation is a one-shot
      CLI call that exits immediately.

      Once the hook is installed (on by default -- see `rtk-status`), every Bash
      command Claude Code, Codex, Cursor, Vibe, OpenCode or Pi runs is transparently
      rewritten through `rtk` first -- no behavior change needed from you. Non-Bash
      tools and `WebSearch` are out of scope; use explicit `rtk <cmd>` there.

      `rtk bypass -- <command>`: run a command with zero filtering, still
      tracked in `rtk gain`. Only when filtered output is actually
      insufficient -- exact byte-for-byte content needed, full output to
      quote verbatim, or filtering visibly dropped something required. Never
      from habit, caution, or a feeling you "should" see more.

      Savings summary: `rtk gain`.
  '';

  codexHooksDoctor = pkgs.writeShellScriptBin "codex-hooks-doctor" ''
    set -u

    requirements="/etc/codex/requirements.toml"
    hooks_dir="/etc/codex/hooks"
    failures=0

    pass() { echo "PASS: $*"; }
    warn() { echo "WARN: $*"; }
    fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

    echo "Codex managed hooks doctor"
    echo

    if [ -r "$requirements" ]; then
      pass "requirements file exists: $requirements"
    else
      fail "requirements file missing: $requirements"
    fi

    if [ -r "$requirements" ] && grep -q "ai-observe\|phoenix\|opentelemetry" "$requirements"; then
      fail "obsolete Phoenix observability hook remains in requirements"
    else
      pass "no obsolete Phoenix observability hook configured"
    fi

    if [ -e "$hooks_dir/headroom-ensure" ]; then
      pass "managed hook exists: $hooks_dir/headroom-ensure"
    else
      fail "managed hook missing: $hooks_dir/headroom-ensure"
    fi

    # rtk's own binary is the registered PreToolUse command now (rtk hook
    # codex), not a managed file under $hooks_dir -- see rtk.nix's comment on
    # codexRequirementsSettings.PreToolUse in hosts/shared/codex.nix.
    if [ -r "$requirements" ] && grep -q "rtk hook codex" "$requirements"; then
      payload='{"cwd":"$PWD","tool_name":"Bash","tool_input":{"command":"true"}}'
      if printf '%s' "$payload" | ${pkgs.coreutils}/bin/timeout 10s ${pkgs.rtk}/bin/rtk hook codex >/dev/null 2>&1; then
        pass "RTK PreToolUse hook completes within 10s"
      else
        fail "RTK PreToolUse hook failed or exceeded 10s"
      fi
    else
      fail "RTK PreToolUse hook is not registered"
    fi

    if ${pkgs.curl}/bin/curl -fsS --connect-timeout 0.2 --max-time 1 http://127.0.0.1:8787/health >/dev/null 2>&1; then
      pass "Headroom health endpoint responds"
    else
      warn "Headroom is not healthy; SessionStart hook will attempt startup"
    fi

    echo
    if [ "$failures" -gt 0 ]; then
      echo "Result: FAIL ($failures check(s))"
      exit 1
    fi

    echo "Result: PASS"
  '';

  # Read from the installed rtk package's own source: the binary embeds this
  # exact file (`include_str!` in src/hooks/init/opencode.rs) and writes it on
  # `rtk init -g --opencode`, so linking it keeps the plugin in lockstep with
  # the rtk version instead of a hand-captured copy going stale. The plugin
  # judges each rewrite against OpenCode's permission rules so it never lifts a
  # deny or silences an ask (rtk #4195). Requires OpenCode >= 1.18.29
  # (hooks/opencode/README.md); an older OpenCode fails to start with it. No
  # other writer of this path in this repo, so a plain home.file is enough; no
  # mkJsonMergeActivation needed since this isn't a shared-key merge.
  opencodePluginSource = pkgs.rtk.src + "/hooks/opencode/rtk.ts";

  # Same pattern for pi: `rtk init --agent pi --global` copies this exact file to
  # ~/.pi/agent/extensions/rtk.ts (rtk src/hooks/init/pi.rs; hooks/pi/README.md), and pi
  # loads every ~/.pi/agent/extensions/*.ts as a global extension by itself
  # (pi-coding-agent docs/extensions.md), so a Nix store link is the whole install. It
  # rewrites through `rtk rewrite` on PATH and registers as a no-op when rtk is missing or
  # too old. rtk's own installer also writes a Pi/OMP ownership sidecar next to the file;
  # with no sidecar rtk treats ownership as uncertain and never claims the file.
  piExtensionSource = pkgs.rtk.src + "/hooks/pi/rtk.ts";
in
{
  options.rtk = {
    sharedStateDir = mkOption {
      type = types.str;
      default =
        if pkgs.stdenv.hostPlatform.isDarwin then
          "/private/tmp/${config.home.username}/rtk"
        else
          "${config.xdg.stateHome}/rtk";
      description = ''
        Shared RTK runtime state directory used by every agent via
        `tracking.database_path` and `tee.directory` in RTK's own config.
        Darwin defaults to `/private/tmp/$USER/rtk` because Codex's sandbox
        cannot write RTK's upstream default `~/Library/Application Support/rtk`
        data directory, while Claude/Cursor/Vibe can still use the same tmp
        path without special handling.
      '';
    };

    claudeHook.enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Install rtk's PreToolUse hook into Claude Code (transparent command
        compression, via `rtk init --global --auto-patch --hook-only`).
        Self-cleaning: this activation script always runs, and disabling this
        removes exactly rtk's own `hooks.PreToolUse` entry from settings.json
        in every Claude config directory (aiAgents.targets.claude.configDirs),
        leaving every other entry (Orca's, caveman's,
        anything else) untouched. `--hook-only` is required, not optional: a
        plain `rtk init --auto-patch` also tries to append to ~/.claude/CLAUDE.md
        and ~/.claude/RTK.md, both of which are Nix-managed read-only symlinks
        here (caveman.nix/codebase-memory.nix) -- confirmed that fails hard with
        "Permission denied" and aborts before even reaching the settings.json
        patch. `--hook-only` skips CLAUDE.md/RTK.md entirely.
      '';
    };

    cursorHook.enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Install rtk's preToolUse hook into Cursor (~/.cursor/hooks.json), via
        `rtk init --global --agent cursor --auto-patch --hook-only`. Self-cleaning
        like claudeHook.enable above. Note: rtk's own `--agent cursor` is additive
        to its default Claude target, not exclusive -- confirmed even with `claude`
        entirely absent from PATH that this still unconditionally ensures Claude's
        hook is present too, regardless of claudeHook.enable's own value. This is
        upstream rtk behavior, not something this module can separate.
      '';
    };
  };

  config = {
    home.packages = [
      pkgs.rtk

      codexHooksDoctor

      (pkgs.writeShellScriptBin "rtk-status" ''
        set -euo pipefail

        rtk_bin="${pkgs.rtk}/bin/rtk"
        echo "rtk package: ${pkgs.rtk}"
        if [ -x "$rtk_bin" ]; then
          echo "  ok      $rtk_bin"
          "$rtk_bin" --version 2>/dev/null | sed 's/^/  version /'
        else
          echo "  missing $rtk_bin"
        fi
        echo
        echo "RTK config: ${rtkConfigFile}"
        echo "RTK state:  ${cfg.sharedStateDir}"
        echo "RTK DB:     ${rtkHistoryDbFile}"
        echo "RTK tee:    ${rtkTeeDir}"
        echo

        for settings in ${lib.concatMapStringsSep " " (dir: escapeShellArg (claudeSettingsFileFor dir)) claudeConfigDirs}; do
          if [ -f "$settings" ] && ${pkgs.jq}/bin/jq -e \
              '.hooks.PreToolUse[]?.hooks[]? | select(.command == "rtk hook claude")' \
              "$settings" >/dev/null 2>&1; then
            echo "Claude Code hook: installed (rtk hook claude, in $settings)"
          else
            echo "Claude Code hook: not installed in $settings (rtk.claudeHook.enable is currently false, or Claude Code isn't installed yet)"
          fi
        done
        echo

        cursor_hooks=${lib.escapeShellArg cursorHooksFile}
        if [ -f "$cursor_hooks" ] && ${pkgs.jq}/bin/jq -e \
            '.hooks.preToolUse[]? | select(.command == "rtk hook cursor")' \
            "$cursor_hooks" >/dev/null 2>&1; then
          echo "Cursor hook: installed (rtk hook cursor, in $cursor_hooks)"
        else
          echo "Cursor hook: not installed (rtk.cursorHook.enable is currently false, or Cursor isn't installed yet)"
        fi
        echo

        opencode_plugin="$HOME/.config/opencode/plugins/rtk.ts"
        if [ -f "$opencode_plugin" ]; then
          echo "OpenCode plugin: ok      $opencode_plugin (Nix-managed, always present)"
        else
          echo "OpenCode plugin: missing $opencode_plugin"
        fi
        echo
        pi_extension="$HOME/.pi/agent/extensions/rtk.ts"
        if [ -f "$pi_extension" ]; then
          echo "Pi extension:   ok      $pi_extension (Nix-managed, always present)"
        else
          echo "Pi extension:   missing $pi_extension"
        fi
        echo

        codex_requirements="/etc/codex/requirements.toml"
        if [ -f "$codex_requirements" ] && ${pkgs.gnugrep}/bin/grep -q 'rtk hook codex' "$codex_requirements"; then
          echo "Codex hook: installed   (rtk hook codex, managed PreToolUse rewrite via $codex_requirements)"
        else
          echo "Codex hook: missing     (no managed PreToolUse rewrite found)"
        fi
        echo

        vibe_hooks=${lib.escapeShellArg "${config.home.homeDirectory}/.vibe/hooks.toml"}
        if [ -f "$vibe_hooks" ] && ${pkgs.gnugrep}/bin/grep -q 'name = "rtk-rewrite"' "$vibe_hooks"; then
          echo "Vibe hook: installed    (rtk hook vibe, in $vibe_hooks)"
        else
          echo "Vibe hook: not installed (Vibe isn't installed yet, or Home Manager hasn't applied)"
        fi
        echo "Every hook (Claude, Cursor, Codex, Vibe, Pi) and the OpenCode plugin now run the same"
        echo "native rtk processor. Scope is inherent to rtk, not per-agent: only Bash-shaped tool"
        echo "calls get rewritten -- non-Bash tools and WebSearch always bypass it. Use"
        echo "explicit 'rtk <cmd>' there."
        echo

        echo "rtk is a stateless CLI -- no port, no daemon, no launchd agent; nothing to"
        echo "pause/resume the way Headroom's proxies have."
        echo

        if [ -x "$rtk_bin" ]; then
          echo "Savings summary (rtk gain):"
          gain_err="$(mktemp)"
          if "$rtk_bin" gain >"$gain_err.out" 2>"$gain_err"; then
            sed 's/^/  /' "$gain_err.out"
          else
            echo "  rtk gain failed:"
            sed 's/^/    /' "$gain_err"
          fi
          rm -f "$gain_err" "$gain_err.out"
        fi
      '')
    ];

    home.file = {
      ".config/opencode/plugins/rtk.ts".source = opencodePluginSource;
      ".pi/agent/extensions/rtk.ts".source = piExtensionSource;
    };

    agentInstructions.text = rtkInstructions;

    # Self-cleaning, default-on (opt-out) activation for the Claude hook -- mirrors the
    # hosts/shared/claude-code.nix pattern from earlier this session: the script always
    # runs on every switch and converges to whatever claudeHook.enable currently says,
    # in either direction, rather than being a one-shot manual install with no undo path.
    home.activation.rtkConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      config_file=${escapeShellArg rtkConfigFile}
      state_dir=${escapeShellArg cfg.sharedStateDir}
      tee_dir=${escapeShellArg rtkTeeDir}
      db_file=${escapeShellArg rtkHistoryDbFile}

      mkdir -p "$(dirname "$config_file")" "$state_dir" "$tee_dir"

      if [ ! -f "$config_file" ]; then
        printf '%s\n' "" > "$config_file"
      fi

      if ${aiAgentsLib.tomlkitPython}/bin/python3 - "$config_file" "$db_file" "$tee_dir" <<'PY'
import pathlib
import sys
import tomlkit

config_path = pathlib.Path(sys.argv[1])
db_file = sys.argv[2]
tee_dir = sys.argv[3]

try:
    content = config_path.read_text() if config_path.exists() else ""
    doc = tomlkit.parse(content) if content.strip() else tomlkit.document()
except Exception as exc:
    print(f"warning: {config_path} is not valid TOML; skipping RTK config merge ({exc})", file=sys.stderr)
    raise SystemExit(1)

tracking = doc.get("tracking")
if not isinstance(tracking, tomlkit.items.Table):
    tracking = tomlkit.table()
doc["tracking"] = tracking
tracking["database_path"] = db_file

tee = doc.get("tee")
if not isinstance(tee, tomlkit.items.Table):
    tee = tomlkit.table()
doc["tee"] = tee
tee["directory"] = tee_dir

config_path.write_text(tomlkit.dumps(doc))
PY
      then
        :
      else
        true
      fi
    '';

    # One run per Claude Code config directory; `rtk init` honors CLAUDE_CONFIG_DIR.
    home.activation.rtkClaudeHook = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      PATH="${perUserSystemProfileBin}:$PATH"
      if command -v claude >/dev/null 2>&1; then
        ${lib.concatMapStrings (dir: ''
          (
            ${aiAgentsLib.claudeConfigDirEnv dir}
            ${if cfg.claudeHook.enable then ''
              ${pkgs.rtk}/bin/rtk init --global --auto-patch --hook-only || true
            '' else
              aiAgentsLib.mkJsonArrayEntryRemoval {
                configPath = claudeSettingsFileFor dir;
                arrayPath = ".hooks.PreToolUse";
                predicate = ''.hooks[0].command != "rtk hook claude"'';
                invalidJsonWarning = "warning: ${claudeSettingsFileFor dir} is not valid JSON; skipping rtk Claude hook removal";
              }
            }
          )
        '') claudeConfigDirs}
      fi
    '';

    # Same self-cleaning pattern for Cursor. No presence guard here (unlike the Claude
    # branch's `command -v claude` check): Cursor is a GUI app with no reliable CLI
    # binary this repo already checks for elsewhere -- `.cursor/mcp.json`
    # (agent-configs.nix) is likewise written unconditionally whenever its target is
    # enabled, regardless of whether Cursor.app is actually installed on this machine.
    # Enabling this also ensures Claude's hook is present (see cursorHook.enable's
    # description -- confirmed upstream rtk behavior, not something this module invented
    # or can prevent), so the enable branch here intentionally does not skip when
    # claudeHook.enable is false; the two options are independently toggleable but not
    # independently *effective* due to that coupling.
    home.activation.rtkCursorHook = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      ${if cfg.cursorHook.enable then ''
        ${pkgs.rtk}/bin/rtk init --global --agent cursor --auto-patch --hook-only || true
      '' else
        aiAgentsLib.mkJsonArrayEntryRemoval {
          configPath = cursorHooksFile;
          arrayPath = ".hooks.preToolUse";
          predicate = ''.command != "rtk hook cursor"'';
          invalidJsonWarning = "warning: ${cursorHooksFile} is not valid JSON; skipping rtk Cursor hook removal";
        }
      }
    '';
  };
}
