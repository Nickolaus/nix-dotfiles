---
name: nix-skill-onboard
description: Use when adding, importing, pinning, reviewing, or updating Agent Skills in nix-dotfiles repo's aiAgents.catalog. Guides safe onboarding from GitHub, local sources, flake inputs, or vendored copies into Nix-managed catalog with trust, target, validation, and rollout checks.
---

# Nix Skill Onboard

Use this repo-scoped skill to onboard a requested Agent Skill into this repository's Nix-managed `aiAgents.catalog`, or to explain why it fails trust, metadata, or security review. Fit, value, and overlap with installed tools belong to `ai-tool-evaluate`; run it first when that decision is still open.

This skill is itself project-local. Keep its source of truth under `.agents/skills/nix-skill-onboard`; do not add `nix-skill-onboard` to `aiAgents.catalog`.

## Workflow

1. Inspect current state before editing.

   Read:

   - `AGENTS.md`
   - `hosts/shared/ai-agent-catalog.nix`
   - `flake/ai-agent-sources.nix`
   - `home/features/ai/agent-catalog.nix`
   - `hosts/shared/ai-agents-lib.nix`
   - `flake.nix`
   - `scripts/check-config.sh`

   Run `agent-catalog-status` when available. Use `rg` for local search. Do not start with broad Nix checks.

2. Classify the requested skill source.

   Use exactly one trust/source category:

   - `local-authored`: source lives in this repo.
   - `pinned-flake`: source comes from a pinned flake input, usually `flake = false`.
   - `vendored-reviewed`: source is copied into this repo after review.
   - `external-experimental`: visible or reportable, but not implicitly invoked.

3. Review skill metadata and contents.

   Check the candidate `SKILL.md` has frontmatter, `name` matches catalog key, and `description` is specific enough for implicit routing. Reject or revise skills that contain credentials, tokens, private paths, unsafe instructions, unnecessary scripts, or broad registry-install assumptions.

4. Choose explicit targets.

   Use only existing target names -- the closed list is `clientTargets` in `hosts/shared/ai-agents-lib.nix`: `codex`, `claude`, `cursor`, `vibe`, `opencode`, `pi`. In `hosts/shared/ai-agent-catalog.nix`, prefer the derived names over restating the list, so adding a client there needs no edit here. Prefer consistent full fan-out for target-neutral skills:

   ```nix
   targets = allTargets;
   ```

   Narrow the target set only when a skill cannot be followed or safely adapted without agent-specific files, hooks, tools, auth behavior, or runtime semantics. A prose workflow that mentions tools or subagents can still be target-neutral when each client has an equivalent way to execute or degrade the workflow. When narrowing, record the reason near the catalog entry or in the owning feature module so future audits can distinguish intentional exceptions from drift.

   Known target paths (`skillTargetDir` in the same file):

   - Codex, Vibe, OpenCode and Pi use `.agents/skills` (one shared rendered copy).
   - Claude uses `.claude/skills`.
   - Cursor uses `.cursor/skills`.

   Keep target path logic in `hosts/shared/ai-agents-lib.nix`; do not duplicate it in per-skill modules.

   Known target instruction paths (`instructionFiles` in the same file): each of Codex, Vibe, OpenCode and Pi reads a global `AGENTS.md` that links to the shared `~/.agents/AGENTS.md`; Claude reads `~/.claude/CLAUDE.md` (same link); Cursor has no global rules file on disk.

5. Modify the catalog only when appropriate.

   Managed source skill:

   ```nix
   my-skill = {
     source = aiSources.skills.some-source + "/skills/my-skill";
     targets = allTargets;
     trust = "pinned-flake";
     owner = "github:owner/repo";
     implicit = true;
   };
   ```

   Local text skill:

   ```nix
   my-skill = {
     text = ''
       ---
       name: my-skill
       description: Clear trigger description.
       ---

       Instructions.
     '';
     targets = allTargets;
     trust = "local-authored";
     owner = "nix-dotfiles";
     implicit = true;
   };
   ```

   Runtime-owned or experimental skill whose runtime is available on every target:

   ```nix
   my-runtime-skill = {
     targets = allTargets;
     trust = "external-experimental";
     owner = "tool-name";
     implicit = false;
     managed = false;
   };
   ```

   If the runtime-owned capability is only installed or discoverable in some clients, narrow `targets` to those clients and document why.

6. Pin external GitHub sources through Nix.

   Nix flake inputs must be declared statically in `flake.nix`. Add the pinned input there under the AI agent source inputs section, then expose it through the typed registry in `flake/ai-agent-sources.nix`. Pin by release tag when available, otherwise by commit; avoid branch refs unless explicitly requested. Catalog and AI feature modules should consume `flake/ai-agent-sources.nix`, not reach directly into `flake.inputs`.

   ```nix
   # flake.nix
   some-skills = {
     url = "github:owner/repo/<tag-or-commit>";
     flake = false;
   };

   # flake/ai-agent-sources.nix
   skills = {
     some-skills = flake.inputs.some-skills;
   };
   ```

   Then reference `aiSources.skills.some-skills + "/path/to/skill"` from catalog modules.

   Do not use `npx skills add`, `skill-installer`, public registry auto-install, or activation-time downloads as the production rollout mechanism. Use those only for scouting.

7. Validate the changed surface.

   For skill-only catalog edits, run focused checks:

   ```bash
   nixpkgs-fmt --check flake/ai-agent-sources.nix hosts/shared/ai-agent-catalog.nix home/features/ai/agent-catalog.nix hosts/shared/ai-agents-lib.nix
   agent-catalog-check
   agent-catalog-status
   ```

   If Nix files or flake inputs changed, also run:

   ```bash
   nix eval '.#darwinConfigurations.zoidberg.config.home-manager.users."C.Hessel".home.file.".agents/catalog/manifest.json".text' >/dev/null
   ./scripts/check-config.sh
   ```

   If only this repo-scoped skill changes, validate the skill frontmatter and symlink; no Nix evaluation is needed.

## Reporting

Report what was added, trust classification, target availability, validation results, and any reason a requested skill was not onboarded. Keep secrets out of Nix, skill files, plugin manifests, and docs.
