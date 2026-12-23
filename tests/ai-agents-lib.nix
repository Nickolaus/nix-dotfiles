{ lib, pkgs }:
let
  aiAgentsLib = import ../hosts/shared/ai-agents-lib.nix { inherit lib pkgs; };

  # Module-shaped fixture: effectiveServerFor reads every override key
  # unconditionally, so a partial block throws "attribute missing" instead of
  # exercising the merge. Mirrors mcpServerTargetOverrideType in
  # hosts/shared/ai-agents.nix.
  baseServer = {
    type = "stdio";
    url = null;
    command = "base-command";
    args = [ "base-arg" ];
    env = { BASE = "1"; SHARED = "base"; };
    isolateWorkingDirectory = false;
    workingDirectory = null;
    headers = { };
    bearerTokenEnvVar = null;
    inheritEnv = [ ];
    startupTimeoutSec = null;
    targetOverrides = {
      codex = {
        type = null;
        url = null;
        command = "codex-command";
        args = null;
        env = { SHARED = "override"; EXTRA = "2"; };
        isolateWorkingDirectory = null;
        workingDirectory = null;
        headers = { };
        bearerTokenEnvVar = null;
        inheritEnv = null;
        startupTimeoutSec = null;
      };
    };
  };
in
{
  testClientLabelsMirrorTargets = {
    expr = builtins.all (target: builtins.hasAttr target aiAgentsLib.clientLabels) aiAgentsLib.clientTargets
      && builtins.all (label: builtins.elem label aiAgentsLib.clientTargets)
      (builtins.attrNames aiAgentsLib.clientLabels);
    expected = true;
  };

  testInstructionFileKeysAreClients = {
    expr = builtins.all (target: builtins.elem target aiAgentsLib.clientTargets)
      (builtins.attrNames aiAgentsLib.instructionFiles);
    expected = true;
  };

  # Pins the documented deliberate absence (CMT-4): Cursor's User Rules are
  # GUI-only and never reach disk. A "helpful" fix that adds cursor here would
  # create an instruction link Cursor never reads.
  testCursorDeliberatelyHasNoInstructionFile = {
    expr = builtins.hasAttr "cursor" aiAgentsLib.instructionFiles;
    expected = false;
  };

  # Codex, Vibe, OpenCode and pi share ~/.agents/skills; rendering a skill to
  # more than one of them would create same-ID duplicates (pi keeps the first
  # copy and warns, OpenCode lets the later source win).
  testRenderedSkillPathsDedupeSharedClients = {
    expr = aiAgentsLib.renderedSkillPathsFor aiAgentsLib.clientTargets "demo"
      { targets = aiAgentsLib.clientTargets; };
    expected = [ ".agents/skills/demo" ".claude/skills/demo" ".cursor/skills/demo" ];
  };

  testRenderedSkillPathsIntersectEnabledAndSkillTargets = {
    expr = aiAgentsLib.renderedSkillPathsFor [ "claude" "pi" ] "demo"
      { targets = [ "claude" "opencode" ]; };
    expected = [ ".claude/skills/demo" ];
  };

  # Scalars and lists replace base values; env and headers merge.
  testEffectiveServerMergeContract = {
    expr = aiAgentsLib.effectiveServerFor "codex" baseServer;
    expected = baseServer // {
      type = "stdio";
      command = "codex-command";
      args = [ "base-arg" ];
      env = { BASE = "1"; SHARED = "override"; EXTRA = "2"; };
      headers = { };
    };
  };

  testEffectiveServerUnknownTargetThrows = {
    expr = aiAgentsLib.effectiveServerFor "no-such-client" baseServer;
    expectedError.type = "EvalError";
    expectedError.msg = "attribute 'no-such-client' missing";
  };

  testUvxPackageSpecWithExtras = {
    expr = aiAgentsLib.mkUvxPackageSpec {
      package = "headroom-ai";
      version = "1.2.3";
      extras = [ "proxy" ];
    };
    expected = "headroom-ai[proxy]==1.2.3";
  };

  # A regression here breaks every uvx MCP server at runtime, not at eval:
  # --from spec first, each --with dependency next, executable, then args.
  # `launcher` (the store-free recipe for native Windows) is covered by the next test.
  testUvxCommandArgumentOrder = {
    expr = removeAttrs (aiAgentsLib.mkUvxCommand {
      package = "mcp-server-fetch";
      version = "1.0.0";
      executable = "mcp-server-fetch";
      withPackages = [ "dep-a" ];
      args = [ "--flag" ];
    }) [ "launcher" ];
    expected = {
      command = "${pkgs.uv}/bin/uvx";
      args = [ "--from" "mcp-server-fetch==1.0.0" "--with" "dep-a" "mcp-server-fetch" "--flag" ];
    };
  };

  # The Windows rendering of the same call: same argument order, uvx from PATH instead of
  # the store, and npx through `cmd /c` (a .cmd shim needs a shell to start).
  testWindowsStdioCommandFromLauncher = {
    expr = map aiAgentsLib.windowsStdioCommand [
      (aiAgentsLib.mkUvxCommand {
        package = "mcp-server-fetch";
        version = "1.0.0";
        withPackages = [ "dep-a" ];
        args = [ "--flag" ];
      }).launcher
      (aiAgentsLib.mkNpxCommand {
        package = "@x/y";
        version = "1.0.0";
        args = [ "--flag" ];
      }).launcher
    ];
    expected = [
      {
        command = "uvx";
        args = [ "--from" "mcp-server-fetch==1.0.0" "--with" "dep-a" "mcp-server-fetch" "--flag" ];
      }
      {
        command = "cmd";
        args = [ "/c" "npx" "-y" "@x/y@1.0.0" "--flag" ];
      }
    ];
  };

  # What the Windows side looks up on PATH: npx itself, not the `cmd` that starts it.
  testWindowsLauncherProgram = {
    expr = map aiAgentsLib.windowsLauncherProgram [
      (aiAgentsLib.mkUvxCommand { package = "a"; version = "1"; }).launcher
      (aiAgentsLib.mkNpxCommand { package = "b"; version = "1"; }).launcher
      { kind = "exe"; executable = "tool"; }
    ];
    expected = [ "uvx" "npx" "tool" ];
  };
}
