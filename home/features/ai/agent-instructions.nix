{ config, lib, pkgs, ... }:
let
  cfg = config.agentInstructions;

  aiAgentsLib = import ../../../hosts/shared/ai-agents-lib.nix { inherit lib pkgs; };

  agentsMd = pkgs.writeText "AGENTS.md" cfg.text;

  # The shared file itself lives at ~/.agents/AGENTS.md; each client that has a
  # Nix-manageable global instructions path links to the same store copy. The list of
  # those paths and the per-client reasoning live in ai-agents-lib.nix.
  instructionLinks = builtins.attrValues aiAgentsLib.instructionFiles;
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
      OpenCode reads ~/.config/opencode/AGENTS.md as its global context file.
    '';
  };

  config.home.file = lib.mkIf (cfg.text != "") (
    { ".agents/AGENTS.md".source = agentsMd; }
    // builtins.listToAttrs (map (path: {
      name = path;
      value.source = agentsMd;
    }) instructionLinks)
  );
}
