{ config, lib, osConfig ? { }, pkgs, ... }:
let
  cfg = config.agentInstructions;

  agentsMd = pkgs.writeText "AGENTS.md" cfg.text;

  aiAgentsLib = import ../../../hosts/shared/ai-agents-lib.nix { inherit lib pkgs; };
  claudeConfigDirs = aiAgentsLib.claudeConfigDirsFor (osConfig.aiAgents or null);
in
{
  options.agentInstructions.text = lib.mkOption {
    type = lib.types.lines;
    default = "";
    description = ''
      Global instructions every AI agent reads. Feature modules append their
      section here; it renders once to ~/.agents/AGENTS.md, and each agent's
      global instructions path links to that same file. Claude Code reads
      AGENTS.md only at project level, so CLAUDE.md in every Claude config
      directory (aiAgents.targets.claude.configDirs) is a link too.
    '';
  };

  config.home.file = lib.mkIf (cfg.text != "") ({
    ".agents/AGENTS.md".source = agentsMd;
    ".codex/AGENTS.md".source = agentsMd;
    ".vibe/AGENTS.md".source = agentsMd;
    ".config/opencode/AGENTS.md".source = agentsMd;
  } // lib.genAttrs (map (dir: "${dir}/CLAUDE.md") claudeConfigDirs) (_: { source = agentsMd; }));
}
