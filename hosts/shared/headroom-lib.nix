{ lib, pkgs }:
let
  inherit (lib) concatStringsSep escapeShellArg mapAttrsToList optionalAttrs;

  aiAgentsLib = import ./ai-agents-lib.nix { inherit lib pkgs; };

  # Tuning applied to every Headroom proxy instance, whichever launcher starts
  # it.
  tuningEnvironment = {
    # The Anthropic subscription poller polls GET /api/oauth/usage and
    # rescans every ~/.claude/projects transcript while any traffic is
    # active. Claude Code never routes through these proxies (see
    # headroom-status), so under constant Codex traffic it only burns
    # CPU. Codex rate-limit tracking is a separate registry entry and
    # stays on.
    # https://github.com/headroomlabs-ai/headroom/blob/v0.46.0/headroom/proxy/server.py#L2596-L2615
    HEADROOM_NO_SUBSCRIPTION_TRACKING = "1";
    # Kompress (ModernBERT ONNX prose compressor) runs behind a single
    # global execution slot, so concurrent Codex sessions queue on it.
    # Measured here: it produced ~7% of Headroom's token savings while
    # units that reach it took 2.3-2.6 s against 13-159 ms for
    # structural-only units. The global switch, not the per-provider
    # one, so the Anthropic pipeline (unused: Claude Code is not routed
    # here) does not still load the 262 MB model. The structural
    # compressors (SmartCrusher, search, log, code-aware) stay on.
    # https://docs.headroomlabs.ai/docs/proxy (Kompress section)
    HEADROOM_DISABLE_KOMPRESS = "1";
    # The compression threadpool defaults to cpu_count threads that
    # contend for the GIL with the event loop serving every WebSocket.
    # A smaller pool fails open sooner: a queued frame is forwarded
    # uncompressed when it hits its deadline.
    # https://docs.headroomlabs.ai/docs/proxy (--compression-max-workers)
    HEADROOM_COMPRESSION_MAX_WORKERS = "4";
    # Stops the anonymous usage upload, which is on by default. Local
    # /stats are unaffected.
    # https://github.com/headroomlabs-ai/headroom/blob/v0.46.0/headroom/telemetry/beacon.py
    HEADROOM_BEACON = "off";
  };
in
rec {
  # [proxy] pulls in everything the always-on compression proxy needs (fastapi/uvicorn,
  # ONNX Kompress model, MCP server, code-graph watcher). Pinned via `--from` so every
  # invocation resolves the same extras set regardless of caller.
  proxyFrom = aiAgentsLib.mkUvxPackageSpec {
    package = "headroom-ai";
    version = aiAgentsLib.mcpPackageVersions.pypi.headroom;
    extras = [ "proxy" ];
  };

  # The one launch script for a proxy entry of aiAgents.headroom.proxies. Both
  # launchers run it: the launchd agents (home/features/ai/headroom.nix) and the
  # Codex SessionStart fallback (hosts/shared/codex.nix). The launcher only
  # decides where the log goes ($1) and, for the fallback, its runtime dirs.
  #
  # Headroom already writes a size-rotated copy of its log (10 MB x 5) to
  # ~/.headroom/logs/proxy-<port>.log, so $1 only has to hold the current run
  # plus the previous one -- enough to keep a crash traceback across a
  # restart. The script owns the redirect instead of launchd's
  # StandardOutPath/StandardErrorPath because launchd opens those before the
  # script runs, and renaming an open file would keep the new run writing
  # into the rotated copy. Upstream rotation:
  # https://github.com/headroomlabs-ai/headroom/blob/v0.46.0/headroom/proxy/helpers.py
  mkServeScript = name: proxy:
    let
      environment =
        tuningEnvironment
        // optionalAttrs (proxy.anthropicTargetUrl != null) { ANTHROPIC_TARGET_API_URL = proxy.anthropicTargetUrl; }
        // optionalAttrs (proxy.openaiTargetUrl != null) { OPENAI_TARGET_API_URL = proxy.openaiTargetUrl; };
    in
    pkgs.writeShellScript "headroom-proxy-serve-${name}" ''
      set -euo pipefail
      log="$1"
      if [ -f "$log" ]; then
          ${pkgs.coreutils}/bin/mv -f "$log" "$log.1"
      fi
      exec >>"$log" 2>&1
      ${concatStringsSep "\n" (mapAttrsToList (key: value: "export ${key}=${escapeShellArg value}") environment)}
      exec ${pkgs.uv}/bin/uvx --from ${escapeShellArg proxyFrom} headroom proxy \
          --host 127.0.0.1 --port ${toString proxy.port}
    '';
}
