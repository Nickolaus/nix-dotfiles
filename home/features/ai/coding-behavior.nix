{ config, flake, lib, ... }:

let
  inherit (lib) mkEnableOption mkIf;

  cfg = config.aiCodingBehavior;
  aiSources = import ../../../flake/ai-agent-sources.nix { inherit flake; };
  karpathySkillsSrc = aiSources.skills.karpathy-skills;

  # Single point of truth: the pinned `karpathy-skills` flake input's own
  # SKILL.md is embedded verbatim, so bumping the flake input is the only thing
  # needed to keep this in sync (scripts/check-skill-pins.sh reports when the
  # pin lags upstream). Shipped as always-on text rather than as a catalog
  # skill: these rules only help when they hold on every coding turn, and a
  # skill loads only when its description is routed or the user invokes it.
  # The preamble overrides upstream's "if uncertain, stop and ask" rule, which
  # conflicts with the agent harnesses' act-when-you-have-enough-information
  # default.
  karpathySkillFile = karpathySkillsSrc + "/skills/karpathy-guidelines/SKILL.md";
  codingBehaviorInstructions = ''

    These coding-behaviour rules apply whenever you write, review, or refactor
    code -- no trigger phrase needed. What follows is the pinned
    karpathy-guidelines skill definition itself, verbatim from
    ${karpathySkillFile}.

    Precedence: where it says to stop and ask when uncertain, or to present
    multiple interpretations instead of picking one, follow the harness and
    i-have-adhd instead: when you have enough information to act, act, and
    name the assumption or interpretation you chose in the reply. Ask one
    short clarifying question only when the ambiguity would change what you
    build.

    ${builtins.readFile karpathySkillFile}
  '';
in
{
  options.aiCodingBehavior.enable =
    mkEnableOption "always-on coding behaviour rules for AI agents (karpathy-guidelines skill)" // {
      default = true;
    };

  config = mkIf cfg.enable {
    home.file.".codex/AGENTS.md".text = codingBehaviorInstructions;
    home.file.".vibe/AGENTS.md".text = codingBehaviorInstructions;
    home.file.".claude/CLAUDE.md".text = codingBehaviorInstructions;
  };
}
