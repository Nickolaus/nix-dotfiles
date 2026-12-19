{ lib, pkgs }:
let
  aiAgentsLib = import ../hosts/shared/ai-agents-lib.nix { inherit lib pkgs; };
  headroomLib = import ../hosts/shared/headroom-lib.nix { inherit lib pkgs; };

  proxy = {
    port = 8787;
    anthropicTargetUrl = null;
    openaiTargetUrl = "https://api.openai.example";
  };

  script = headroomLib.mkServeScript "shared" proxy;
in
{
  # The launcher's package spec must stay single-sourced from
  # mcpPackageVersions.pypi.headroom (INV-3). Deriving the expected pin from the
  # same field keeps this test valid across version bumps.
  testServeScriptPinsHeadroomFromPackageVersions = {
    expr = lib.hasInfix
      ("--from 'headroom-ai[proxy]==" + aiAgentsLib.mcpPackageVersions.pypi.headroom + "'")
      script.text;
    expected = true;
  };

  testServeScriptExportsTuningEnvironment = {
    expr = builtins.all (needle: lib.hasInfix needle script.text) [
      "export HEADROOM_NO_SUBSCRIPTION_TRACKING=1"
      "export HEADROOM_DISABLE_KOMPRESS=1"
      "export HEADROOM_COMPRESSION_MAX_WORKERS=4"
      "export HEADROOM_BEACON=off"
    ];
    expected = true;
  };

  # Only a configured upstream is exported: anthropicTargetUrl is null here,
  # so the Anthropic route keeps Headroom's own default.
  testServeScriptRoutesConfiguredUpstreamsOnly = {
    expr = lib.hasInfix "export OPENAI_TARGET_API_URL=https://api.openai.example" script.text
      && !lib.hasInfix "ANTHROPIC_TARGET_API_URL" script.text;
    expected = true;
  };

  testServeScriptBindsLoopbackOnProxyPort = {
    expr = lib.hasInfix "uvx --from" script.text
      && lib.hasInfix "--host 127.0.0.1 --port 8787" script.text;
    expected = true;
  };
}
