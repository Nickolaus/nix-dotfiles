{ config, lib, ... }:

let
  inherit (lib) mkEnableOption mkIf;

  cfg = config.aiCommitWorkflow;

  # Agent-facing commit rules. The rules themselves live in the git-commit skill
  # (github.com/Nickolaus/skills); this file only says when to commit and points
  # to it, so the two never drift apart.
  commitWorkflowInstructions = ''

    ## Commits

    Commit only when the user asks. Before every commit, load the `git-commit`
    skill and follow it; it covers staging, folding fixes, rewriting and the
    message format. If it is not installed, say so and ask before committing.
  '';
in
{
  options.aiCommitWorkflow.enable =
    mkEnableOption "commit workflow rules for headless AI agents" // {
      default = true;
    };

  config = mkIf cfg.enable {
    agentInstructions.sections = [{
      name = "commits";
      text = commitWorkflowInstructions;
    }];
  };
}
