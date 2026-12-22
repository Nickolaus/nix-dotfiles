{ config, lib, pkgs, ... }:
let
  inherit (lib) mkOption types;

  cfg = config.agentInstructions;

  aiAgentsLib = import ../../../hosts/shared/ai-agents-lib.nix { inherit lib pkgs; };

  sectionType = types.submodule ({ ... }: {
    options = {
      name = mkOption {
        type = types.str;
        description = "Stable section identifier, used in assertion messages.";
      };

      text = mkOption {
        type = types.lines;
        description = "Markdown of this section, exactly as it is rendered.";
      };

      platforms = mkOption {
        type = types.listOf (types.enum aiAgentsLib.platforms);
        default = aiAgentsLib.platforms;
        description = ''
          Platforms whose global instructions carry this section. A section that tells the
          agent to run something only a Nix host provides (aiAgentsLib.windowsDeniedReferences)
          must leave out "windows".
        '';
      };
    };
  });

  # Sections render in definition order joined by a newline -- the merge `types.lines` uses --
  # so splitting a `lines` text into sections changes no byte of a host whose platform every
  # section carries. Order comes from the module system (lib.mkBefore / mkAfter on the list),
  # never from the names.
  renderFor = platform:
    lib.concatStringsSep "\n"
      (map (section: section.text) (builtins.filter (section: builtins.elem platform section.platforms) cfg.sections));

  agentsMd = pkgs.writeText "AGENTS.md" cfg.text;

  # The shared file itself lives at ~/.agents/AGENTS.md; each client that has a
  # Nix-manageable global instructions path links to the same store copy. The list of
  # those paths and the per-client reasoning live in ai-agents-lib.nix.
  instructionLinks = builtins.attrValues aiAgentsLib.instructionFiles;

  sectionNames = map (section: section.name) cfg.sections;
in
{
  options.agentInstructions = {
    sections = mkOption {
      type = types.listOf sectionType;
      default = [ ];
      description = ''
        Global instructions every AI agent reads, one entry per feature module. They render
        once per platform: on this host to ~/.agents/AGENTS.md, which each agent's global
        instructions path links to (Codex, Vibe, OpenCode and pi each read their own
        AGENTS.md there; Claude Code reads AGENTS.md only at project level, so
        ~/.claude/CLAUDE.md is a link too; Cursor has no global rules file on disk, so it
        gets no link), and for native Windows into the bundle of
        home/features/ai/windows-bundle.nix.
      '';
    };

    text = mkOption {
      type = types.str;
      readOnly = true;
      default = renderFor aiAgentsLib.hostPlatformName;
      defaultText = lib.literalMD "the `agentInstructions.sections` whose platforms include this host's platform";
      description = "The rendered global instructions of this host. Set `agentInstructions.sections` instead.";
    };

    windowsText = mkOption {
      type = types.str;
      readOnly = true;
      default = renderFor "windows";
      defaultText = lib.literalMD "the `agentInstructions.sections` whose platforms include `windows`";
      description = "The global instructions rendered for native Windows (home/features/ai/windows-bundle.nix).";
    };
  };

  config = {
    assertions =
      [{
        assertion = lib.unique sectionNames == sectionNames;
        message = "agentInstructions.sections names must be unique; duplicated: "
          + lib.concatStringsSep ", " (lib.unique (builtins.filter (n: lib.count (m: m == n) sectionNames > 1) sectionNames));
      }]
      ++ map
        (section:
          let denied = aiAgentsLib.windowsDeniedReferencesIn section.text;
          in {
            assertion = !(builtins.elem "windows" section.platforms) || denied == [ ];
            message = "agentInstructions.sections.${section.name}.platforms must not include \"windows\": its text references ${lib.concatStringsSep ", " denied}, which native Windows does not have.";
          })
        cfg.sections;

    home.file = lib.mkIf (cfg.text != "") (
      { ".agents/AGENTS.md".source = agentsMd; }
      // builtins.listToAttrs (map (path: {
        name = path;
        value.source = agentsMd;
      }) instructionLinks)
    );
  };
}
