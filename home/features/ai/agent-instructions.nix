{ config, lib, pkgs, ... }:
let
  cfg = config.agentInstructions;

  agentsMd = pkgs.writeText "AGENTS.md" cfg.text;
in
{
  options.agentInstructions.text = lib.mkOption {
    type = lib.types.lines;
    default = "";
    description = ''
      Global instructions every AI agent reads. Feature modules append their
      section here; it renders once to ~/.agents/AGENTS.md, and each agent's
      global instructions path links to that same file. Claude Code reads
      AGENTS.md only at project level, so ~/.claude/CLAUDE.md is a link too.
    '';
  };

  config.home.file = lib.mkIf (cfg.text != "") {
    ".agents/AGENTS.md".source = agentsMd;
    ".codex/AGENTS.md".source = agentsMd;
    ".vibe/AGENTS.md".source = agentsMd;
    ".claude/CLAUDE.md".source = agentsMd;
    ".config/opencode/AGENTS.md".source = agentsMd;
  };
}
