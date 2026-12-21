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
      global instructions path links to that same file (Codex, Vibe, OpenCode and
      pi each read their own AGENTS.md there). Claude Code reads AGENTS.md only at
      project level, so ~/.claude/CLAUDE.md is a link too. Cursor has no global
      rules file on disk, so it gets no link.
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
