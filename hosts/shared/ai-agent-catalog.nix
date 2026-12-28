{ config, flake, lib, pkgs, ... }:

let
  inherit (lib) mkEnableOption mkIf mkOption types;

  aiAgentsLib = import ./ai-agents-lib.nix { inherit lib pkgs; };

  # Every skill below that names its clients uses this list (full fan-out), or the
  # Cursor-less subset where the integration is deliberately different -- never a
  # hand-maintained per-skill copy of the client names.
  clientType = types.enum aiAgentsLib.clientTargets;
  allTargets = aiAgentsLib.clientTargets;
  targetsWithoutCursor = lib.remove "cursor" allTargets;
  trustType = types.enum [
    "local-authored"
    "pinned-flake"
    "vendored-reviewed"
    "external-experimental"
  ];

  aiSources = import ../../flake/ai-agent-sources.nix { inherit flake; };
  cavemanSrc = aiSources.skills.caveman;
  gstackSrc = aiSources.skills.gstack;
  mattpocockSkillsSrc = aiSources.skills.mattpocock-skills;
  iHaveAdhdSrc = aiSources.skills.i-have-adhd;
  diagramDesignSrc = aiSources.skills.diagram-design;
  nickolausSkillsSrc = aiSources.skills.nickolaus-skills;

  # A skill is implicitly invocable unless its own frontmatter opts out.
  skillIsImplicit = skillMd:
    builtins.match ".*disable-model-invocation: true.*"
      (builtins.head (lib.splitString "\n---\n" skillMd)) == null;

  # Every directory under skills/ is a released skill, so a pin bump needs no
  # catalog edits. Implicit invocation follows each skill's own frontmatter.
  nickolausSkills = builtins.listToAttrs (map
    (name: {
      inherit name;
      value = {
        source = nickolausSkillsSrc + "/skills/${name}";
        targets = allTargets;
        trust = "pinned-flake";
        owner = "github:Nickolaus/skills";
        implicit = skillIsImplicit (builtins.readFile (nickolausSkillsSrc + "/skills/${name}/SKILL.md"));
      };
    })
    (builtins.attrNames (lib.filterAttrs (_: type: type == "directory")
      (builtins.readDir (nickolausSkillsSrc + "/skills")))));

  mattpocockSkill = { category, name, implicit }: {
    inherit name;
    value = {
      source = mattpocockSkillsSrc + "/skills/${category}/${name}";
      # These upstream skills are prose workflows, not bundled tool
      # integrations. Keep them available everywhere; each client adapts
      # tool/subagent mentions to its own supported capabilities.
      targets = allTargets;
      trust = "pinned-flake";
      owner = "github:mattpocock/skills";
      inherit implicit;
    };
  };

  # Upstream's plugin manifest is the curated release list: it excludes
  # deprecated, in-progress and misc skills, so a version bump needs no
  # catalog edits. Implicit invocation follows each skill's own frontmatter.
  mattpocockManifest = builtins.fromJSON
    (builtins.readFile (mattpocockSkillsSrc + "/.claude-plugin/plugin.json"));

  mattpocockSkills = map
    (path:
      let
        parts = lib.splitString "/" path;
        name = lib.last parts;
        skillMd = builtins.readFile (mattpocockSkillsSrc + "/skills/${builtins.elemAt parts 2}/${name}/SKILL.md");
      in
      {
        inherit name;
        category = builtins.elemAt parts 2;
        implicit = skillIsImplicit skillMd;
      })
    mattpocockManifest.skills;

  # Upstream's skill registry marks the output-style skills (suite "output")
  # and lists the standalone ones in preserved_skill_ids. Cloud, agent-native
  # and native-pack skills are deliberately left out: a new upstream skill in
  # an unlisted suite stays opt-in. Implicit invocation follows frontmatter.
  cavemanRegistry = builtins.fromJSON (builtins.readFile (cavemanSrc + "/skills/registry.json"));

  cavemanSkills = lib.unique (
    cavemanRegistry.preserved_skill_ids
    ++ map (skill: skill.id)
      (builtins.filter (skill: builtins.elem "output" (skill.suites or [ ])) cavemanRegistry.skills)
  );

  # Upstream skills this catalog deliberately does not install, surfaced by
  # agent-catalog-check so a new upstream skill is noticed, not silently ignored.
  mattpocockOnboarded = map (skill: skill.name) mattpocockSkills;
  mattpocockNotOnboarded = lib.concatMap
    (category:
      lib.filter (name: !(builtins.elem name mattpocockOnboarded))
        (builtins.attrNames (lib.filterAttrs (_: type: type == "directory")
          (builtins.readDir (mattpocockSkillsSrc + "/skills/${category}")))))
    (builtins.attrNames (lib.filterAttrs (_: type: type == "directory")
      (builtins.readDir (mattpocockSkillsSrc + "/skills"))));
  cavemanNotOnboarded = lib.filter (id: !(builtins.elem id cavemanSkills))
    (map (skill: skill.id) cavemanRegistry.skills);

  browserQaLabSkill = ''
    ---
    name: browser-qa-lab
    description: "Use when validating browser UI, frontend behavior, screenshots, persisted browser state, or user-flow QA with the existing web MCP profile and curated gstack browser references."
    ---

    # Browser QA Lab

    Use this skill for browser-facing QA of a local app, site, or frontend flow.

    Repo policy:
    - Use the existing `mcp-profile-web` profile when browser MCP tools are needed.
    - The profile owns `chrome-devtools` and `puppeteer`.
    - Do not run raw gstack `/browse`, `/qa`, `/qa-only`, `$B`, setup, upgrade, telemetry, tunnel, pair-agent, ngrok, or GBrain flows from the upstream references.
    - Do not add a long-lived browser daemon.

    Curated upstream references from the pinned `github:garrytan/gstack` input are rendered under `references/`.
    Read them for browser QA ideas, evidence patterns, and flow coverage, but follow this file's repo policy first.

    QA workflow:
    1. Run `ai-receipt-status` before QA and treat commit mismatch warnings as stale evidence.
    2. Identify target URL, expected flow, and any required local server command from repo context.
    3. Exercise the user flow with available browser MCP tools; include stateful behavior when relevant.
    4. Capture concise evidence: screenshot names, tested URL, viewport, and pass/fail result.
    5. Do not store cookies, tokens, localStorage secrets, prompts, raw logs, full paths, or full file contents in notes.
    6. After QA, log outcome with `ai-receipt-log --kind qa --status <pass|fail|needs-work|blocked> --summary <text> --evidence <text>`.

    If the web MCP profile is not available, say to run `mcp-profile-onboard web <repo>` and start a new agent session. Use non-browser checks only when they still answer the QA question.
  '';

  browserQaLabReferences = {
    "references/BROWSER.md" = builtins.readFile (gstackSrc + "/BROWSER.md");
    "references/browse/SKILL.md" = builtins.readFile (gstackSrc + "/browse/SKILL.md");
    "references/qa-only/SKILL.md" = builtins.readFile (gstackSrc + "/qa-only/SKILL.md");
  };

  graphifyAutoSkill = ''
    ---
    name: graphify-auto
    description: "Use when working in a repository and the task needs codebase architecture, code relationships, implementation planning, ticket-driven investigation, Graphify, graphify-out, or a persistent project graph. Ensures the repo's Graphify graph exists and is current on demand before querying or falling back."
    ---

    # Graphify Auto

    When a repository task benefits from Graphify context, run `graphify-ensure` from the repo root before saying no graph exists.

    Workflow:
    1. If inside a git repo, run `graphify-ensure`.
    2. If `graphify-out/graph.json` or `graphify-out/graph.json.gz` exists after that, use Graphify's normal query/path/explain flow for codebase-oriented questions.
    3. If `graphify-ensure` is unavailable or fails, use repo-scoped codebase-memory when available.
    4. Fall back to `rg` only for narrow text probes or when graph/codebase MCP options are unavailable.

    Ticket-driven work:
    - Fetch ticket body first.
    - If Jira/Atlassian returns app-shell HTML, login pages, or opaque connector output twice, ask for pasted ticket text.
    - If Atlassian MCP tools are absent, say the client needs a direct Atlassian HTTP MCP entry plus OAuth: `mcp-profile-onboard atlassian <repo>`, then log in (Codex: `codex mcp login atlassian`; Claude Code: `/mcp`; Cursor: its MCP settings), then a new session.
  '';

  codebaseMemoryAutoSrc = ../../.agents/skills/codebase-memory-auto;

  skillType = types.submodule ({ ... }: {
    options = {
      source = mkOption {
        type = types.nullOr types.path;
        default = null;
        description = "Canonical skill directory containing SKILL.md. Rendered as a Home Manager source link.";
      };

      text = mkOption {
        type = types.nullOr types.lines;
        default = null;
        description = "Generated SKILL.md contents for local-authored catalog skills.";
      };

      extraFiles = mkOption {
        type = types.attrsOf types.lines;
        default = { };
        description = "Additional files rendered relative to the skill directory for curated reference slices.";
      };

      scanExtraFiles = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Whether the SkillSpector pre-rebuild gate scans `extraFiles` alongside
          SKILL.md. Set false when `extraFiles` is verbatim third-party
          documentation bundled as read-only reference material rather than
          agent-facing instructions -- SkillSpector's static scanner cannot
          distinguish "documentation describing a tool" from "instructions for
          an agent" and will flag ordinary prose in large upstream docs as if
          it were live skill content. The files are still rendered and shipped
          either way; this only narrows what gets scanned.
        '';
      };

      targets = mkOption {
        type = types.listOf clientType;
        default = allTargets;
        description = "Agent clients that should receive this catalog skill.";
      };

      platforms = mkOption {
        type = types.listOf (types.enum aiAgentsLib.platforms);
        default = aiAgentsLib.platforms;
        description = ''
          Platforms this skill may be rendered for. Home Manager renders every managed skill
          on its own host; `windows` decides whether the native Windows bundle
          (home/features/ai/windows-bundle.nix) carries it. A skill that depends on a
          Nix-provided command, hook or MCP profile (aiAgentsLib.windowsDeniedReferences) must
          leave out "windows".
        '';
      };

      trust = mkOption {
        type = trustType;
        default = "local-authored";
        description = "Reviewed provenance level for this skill.";
      };

      implicit = mkOption {
        type = types.bool;
        default = true;
        description = "Whether the skill may be implicitly invoked by matching its description.";
      };

      owner = mkOption {
        type = types.str;
        default = "local";
        description = "Human-readable owner or upstream provenance label.";
      };

      managed = mkOption {
        type = types.bool;
        default = true;
        description = "Whether the catalog renders this skill. Runtime-owned entries are reported but not written.";
      };
    };
  });

  roleType = types.submodule ({ ... }: {
    options = {
      description = mkOption {
        type = types.str;
        default = "";
        description = "Short role description. Roles are declared but not rendered in the first catalog slice.";
      };

      prompt = mkOption {
        type = types.lines;
        default = "";
        description = "Role system/developer prompt. Roles are declared but not rendered in the first catalog slice.";
      };

      targets = mkOption {
        type = types.listOf clientType;
        default = [ "codex" "claude" ];
        description = "Agent clients intended for this role.";
      };

      tools = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Neutral tool names intended for later target-specific role rendering.";
      };

      deniedTools = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Neutral denied tool names intended for later target-specific role rendering.";
      };

      model = mkOption {
        type = types.str;
        default = "inherit";
        description = "Target model hint for later role rendering.";
      };

      effort = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Target reasoning-effort hint for later role rendering.";
      };

      maxTurns = mkOption {
        type = types.nullOr types.int;
        default = null;
        description = "Turn limit hint for later role rendering.";
      };

      skills = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Catalog skill names this role expects.";
      };

      mcpServers = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "aiAgents.mcpServers names this role expects.";
      };

      sandboxMode = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Target sandbox hint for later role rendering.";
      };

      isolation = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Target isolation hint for later role rendering.";
      };
    };
  });

  pluginType = types.submodule ({ ... }: {
    options = {
      targets = mkOption {
        type = types.listOf clientType;
        default = [ "codex" ];
        description = "Agent clients intended for this plugin. Plugins are declared but not rendered in the first catalog slice.";
      };

      source = mkOption {
        type = types.nullOr types.path;
        default = null;
        description = "Local or pinned plugin source directory.";
      };

      installation = mkOption {
        type = types.enum [ "AVAILABLE" "INSTALLED" "DISABLED" ];
        default = "AVAILABLE";
        description = "Future marketplace installation policy.";
      };

      category = mkOption {
        type = types.str;
        default = "Productivity";
        description = "Future marketplace category.";
      };
    };
  });

  skillNamePattern = "^[a-z0-9]+(-[a-z0-9]+)*$";
  validSkillName = name: builtins.match skillNamePattern name != null;
  trimScalar = value:
    let
      trimmed = lib.trim value;
      len = builtins.stringLength trimmed;
    in
    if len >= 2 && lib.hasPrefix "\"" trimmed && lib.hasSuffix "\"" trimmed then
      builtins.substring 1 (len - 2) trimmed
    else if len >= 2 && lib.hasPrefix "'" trimmed && lib.hasSuffix "'" trimmed then
      builtins.substring 1 (len - 2) trimmed
    else
      trimmed;
  canReadSkillText = skill:
    skill.text != null || (skill.source != null && builtins.pathExists (skill.source + "/SKILL.md"));
  skillText = skill:
    if skill.text != null then
      skill.text
    else
      builtins.readFile (skill.source + "/SKILL.md");
  takeUntilFrontmatterEnd = lines:
    if lines == [ ] then
      [ ]
    else
      let
        line = builtins.head lines;
      in
      if lib.trim line == "---" then
        [ ]
      else
        [ line ] ++ takeUntilFrontmatterEnd (builtins.tail lines);
  frontmatterLines = text:
    let
      lines = lib.splitString "\n" text;
    in
    if lines != [ ] && lib.trim (builtins.head lines) == "---" then
      takeUntilFrontmatterEnd (builtins.tail lines)
    else
      [ ];
  frontmatterValue = key: text:
    let
      matches = builtins.filter (match: match != null)
        (map (line: builtins.match "${key}:[[:space:]]*(.*)" line) (frontmatterLines text));
    in
    if matches == [ ] then null else trimScalar (builtins.head (builtins.head matches));
  hasFrontmatter = text:
    let
      lines = lib.splitString "\n" text;
    in
    lines != [ ] && lib.trim (builtins.head lines) == "---"
    && builtins.any (line: lib.trim line == "---") (builtins.tail lines);

  cfg = config.aiAgents.catalog;
in
{
  options.aiAgents.catalog = {
    enable = mkEnableOption "Nix-managed AI agent catalog" // {
      default = true;
    };

    upstreamNotOnboarded = mkOption {
      type = types.attrsOf (types.listOf types.str);
      default = { };
      description = "Upstream skills each pinned source ships that this catalog deliberately leaves out.";
    };

    skills = mkOption {
      type = types.attrsOf skillType;
      default =
        builtins.listToAttrs
          (map
            (skill: {
              name = skill;
              value = {
                source = cavemanSrc + "/skills/${skill}";
                # Default caveman behavior comes from the managed global
                # instructions file plus the Claude hooks in caveman.nix; the
                # marketplace plugin is removed there, so skills ship from here.
                targets = allTargets;
                # caveman-stats only relays what caveman's Claude Code hooks compute, and
                # those hooks are installed by caveman.nix on a Nix host only.
                # caveman-help keeps "windows" although its README.md lists /caveman-stats:
                # the agent reads only its SKILL.md, which does not; the README line names a
                # slash command (unknown on Windows, harmless), not a Nix-provided binary or
                # path, so it is not a windowsDeniedReferences entry. Leaving caveman-help out
                # would drop the card for the caveman skills Windows does get.
                platforms = if skill == "caveman-stats" then [ "linux" "darwin" ] else aiAgentsLib.platforms;
                trust = "pinned-flake";
                owner = "caveman";
                implicit = skillIsImplicit (builtins.readFile (cavemanSrc + "/skills/${skill}/SKILL.md"));
              };
            })
            cavemanSkills)
        // builtins.listToAttrs
          (map
            (skill: mattpocockSkill { inherit (skill) category name implicit; })
            mattpocockSkills)
        // nickolausSkills
        // {
          browser-qa-lab = {
            text = browserQaLabSkill;
            extraFiles = browserQaLabReferences;
            # ~3800 lines of verbatim upstream gstack architecture/maintainer
            # docs, bundled as read-only reference material for QA ideas --
            # not agent-facing instructions. SkillSpector flags ordinary prose
            # in them as live skill content (investigated 2026-09-09: sampled
            # findings were a "never substitute unit tests for browser QA"
            # line read as an anti-refusal jailbreak, a `chmod 600` that
            # *restricts* a token file read as privilege escalation, and a
            # `/pair-agent` connection-setup comment read as prompt leakage).
            # browserQaLabSkill's own SKILL.md, the only agent-facing content
            # here, scans clean on its own.
            scanExtraFiles = false;
            # Its repo policy routes through mcp-profile-web and ai-receipt-log.
            platforms = [ "linux" "darwin" ];
            targets = allTargets;
            trust = "pinned-flake";
            owner = "github:garrytan/gstack via nix-dotfiles policy";
            implicit = true;
          };

          graphify-auto = {
            text = graphifyAutoSkill;
            # Cursor Graphify integration is rule-file based and managed by
            # graphify.nix/project onboarding, not this user skill catalog.
            targets = targetsWithoutCursor;
            # graphify-ensure is a Nix-installed helper.
            platforms = [ "linux" "darwin" ];
            trust = "local-authored";
            owner = "graphify";
            implicit = true;
          };

          codebase-memory-auto = {
            source = codebaseMemoryAutoSrc;
            # This skill repairs .codex/config.toml and is intentionally
            # Codex-scoped; shared instructions still mention CBM fallback.
            targets = [ "codex" ];
            # The codebase-memory MCP server it repairs exists only on a Nix host.
            platforms = [ "linux" "darwin" ];
            trust = "local-authored";
            owner = "nix-dotfiles";
            implicit = true;
          };

          graphify = {
            # Runtime-owned entry mirrors Graphify's supported global skill
            # install surfaces; Cursor uses project-local rule files instead.
            targets = targetsWithoutCursor;
            platforms = [ "linux" "darwin" ];
            trust = "external-experimental";
            owner = "graphify";
            implicit = false;
            managed = false;
          };

          chonkie = {
            targets = allTargets;
            platforms = [ "linux" "darwin" ];
            trust = "external-experimental";
            owner = "github:chonkie-inc/skills";
            implicit = false;
            managed = false;
          };

          i-have-adhd = {
            source = iHaveAdhdSrc + "/skills/i-have-adhd";
            # Upstream opts out of implicit invocation twice: frontmatter
            # `disable-model-invocation: true` (Claude Code, Cursor, Vibe, OpenCode
            # and pi all honor it) and agents/openai.yaml
            # `policy.allow_implicit_invocation: false` (Codex reads only this).
            # implicit=false records that; it does not
            # change rendering. The always-on behavior comes from
            # home/features/ai/adhd.nix injecting the same SKILL.md verbatim
            # into CLAUDE.md/AGENTS.md, not from this flag.
            targets = allTargets;
            trust = "pinned-flake";
            owner = "github:ayghri/i-have-adhd";
            implicit = false;
          };

          diagram-design = {
            source = diagramDesignSrc + "/skills/diagram-design";
            # Owns standalone diagram files (HTML/SVG, PNG export) and restyling
            # existing draw.io, Mermaid, or Excalidraw sources; it never emits
            # Mermaid. Diagrams that live in Markdown stay inline Mermaid.
            # Branding persists in ~/.diagram-design/profiles plus a project
            # .diagram-design marker, since the store copy is read-only.
            targets = allTargets;
            trust = "pinned-flake";
            owner = "github:cathrynlavery/diagram-design";
            implicit = skillIsImplicit (builtins.readFile (diagramDesignSrc + "/skills/diagram-design/SKILL.md"));
          };
        };
      description = "Declarative reusable AI-agent skills.";
    };

    roles = mkOption {
      type = types.attrsOf roleType;
      default = { };
      description = "Neutral role declarations. First catalog slice validates references but does not render role files.";
    };

    plugins = mkOption {
      type = types.attrsOf pluginType;
      default = { };
      description = "Plugin declarations. First catalog slice validates sources but does not render marketplace files.";
    };
  };

  config = mkIf (config.aiAgents.enable && cfg.enable) {
    aiAgents.catalog.upstreamNotOnboarded = {
      "github:mattpocock/skills" = mattpocockNotOnboarded;
      caveman = cavemanNotOnboarded;
    };

    assertions =
      lib.mapAttrsToList
        (name: skill: {
          assertion = !skill.managed || ((skill.source != null) != (skill.text != null));
          message = "aiAgents.catalog.skills.${name} must set exactly one of source or text when managed.";
        })
        cfg.skills
      ++ lib.mapAttrsToList
        (name: skill: {
          assertion = skill.extraFiles == { } || (skill.managed && skill.text != null);
          message = "aiAgents.catalog.skills.${name}.extraFiles requires a managed text skill.";
        })
        cfg.skills
      ++ lib.mapAttrsToList
        (name: skill: {
          assertion = skill.source == null || builtins.pathExists (skill.source + "/SKILL.md");
          message = "aiAgents.catalog.skills.${name}.source must contain SKILL.md.";
        })
        cfg.skills
      ++ lib.mapAttrsToList
        (name: skill: {
          assertion = !skill.managed || validSkillName name;
          message = "aiAgents.catalog.skills.${name} must match Agent Skills naming rules: lowercase alphanumeric plus single hyphens.";
        })
        cfg.skills
      ++ lib.mapAttrsToList
        (name: skill: {
          assertion = !skill.managed || (canReadSkillText skill && hasFrontmatter (skillText skill));
          message = "aiAgents.catalog.skills.${name} must have SKILL.md YAML frontmatter.";
        })
        cfg.skills
      ++ lib.mapAttrsToList
        (name: skill: {
          assertion = !skill.managed || (canReadSkillText skill && frontmatterValue "name" (skillText skill) == name);
          message = "aiAgents.catalog.skills.${name} SKILL.md frontmatter name must equal the catalog key.";
        })
        cfg.skills
      ++ lib.mapAttrsToList
        (name: skill: {
          assertion =
            !skill.managed
            || (canReadSkillText skill && frontmatterValue "description" (skillText skill) != null && frontmatterValue "description" (skillText skill) != "");
          message = "aiAgents.catalog.skills.${name} SKILL.md frontmatter description must be non-empty.";
        })
        cfg.skills
      # Home Manager renders managed skills by `targets` alone, so `platforms` must agree.
      ++ lib.mapAttrsToList
        (name: skill: {
          assertion = !skill.managed || skill.targets == [ ] || builtins.elem aiAgentsLib.hostPlatformName skill.platforms;
          message = "aiAgents.catalog.skills.${name}.platforms must include \"${aiAgentsLib.hostPlatformName}\" while the skill is managed and targeted: this host renders it.";
        })
        cfg.skills
      # A skill that may reach native Windows must not tell the agent to run what only a Nix
      # host provides. SKILL.md and generated extraFiles are checked here; every other file of
      # a source skill is scanned in the built bundle (home/features/ai/windows-bundle.nix).
      ++ lib.mapAttrsToList
        (name: skill:
          let
            denied = lib.unique (lib.concatMap aiAgentsLib.windowsDeniedReferencesIn
              ([ (skillText skill) ] ++ builtins.attrValues skill.extraFiles));
          in
          {
            assertion = !skill.managed || !(builtins.elem "windows" skill.platforms) || !canReadSkillText skill || denied == [ ];
            message = "aiAgents.catalog.skills.${name}.platforms must not include \"windows\": the skill references ${lib.concatStringsSep ", " denied}, which native Windows does not have.";
          })
        cfg.skills
      ++ lib.mapAttrsToList
        (name: skill: {
          assertion = skill.trust != "external-experimental" || (!skill.implicit);
          message = "aiAgents.catalog.skills.${name} has external-experimental trust and must set implicit = false.";
        })
        cfg.skills
      ++ lib.concatMap
        (roleName:
          let
            role = cfg.roles.${roleName};
            unknownSkills = builtins.filter (skill: !(builtins.hasAttr skill cfg.skills)) role.skills;
            unknownServers = builtins.filter (server: !(builtins.hasAttr server config.aiAgents.mcpServers)) role.mcpServers;
          in
          [
            {
              assertion = unknownSkills == [ ];
              message =
                "aiAgents.catalog.roles.${roleName}.skills references unknown catalog skills: "
                + builtins.concatStringsSep ", " unknownSkills;
            }
            {
              assertion = unknownServers == [ ];
              message =
                "aiAgents.catalog.roles.${roleName}.mcpServers references unknown aiAgents.mcpServers: "
                + builtins.concatStringsSep ", " unknownServers;
            }
          ])
        (builtins.attrNames cfg.roles)
      ++ lib.mapAttrsToList
        (name: plugin: {
          assertion = plugin.source == null || builtins.pathExists plugin.source;
          message = "aiAgents.catalog.plugins.${name}.source must exist.";
        })
        cfg.plugins;
  };
}
