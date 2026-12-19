# Coding standards: open proposals and rejected tooling

Companion to `CODING_STANDARDS.md`. Nothing here is binding and nothing here is a review
finding. The standard itself stays free of counts and tool inventories so it does not go stale;
this file is where the point-in-time measurements live.

Measurements taken 2026-11-10 and 2026-12-19. Re-measure before acting on any of them.

## Open proposals

### 1. `nixfmt --check` gate in `.githooks/pre-commit`

`nixpkgs-fmt` is archived upstream and replaced by `nixfmt`, the RFC 166 formatter
(`nixfmt --check`; 1.5.0 in nixpkgs). Do not gate on the archived tool. The gate still needs
one reformat commit first; re-measure the non-conforming file count with `nixfmt --check`,
because it differs from the 18 of 80 files measured for `nixpkgs-fmt` on 2026-11-10.

Known cost: the reformat is one large diff, and formatter behaviour differs from `nixpkgs-fmt`.
Re-check the aligned trailing comments in `home/features/packages.nix` and the multi-line
function arguments in `home/features/ssh/keys.nix` before committing it.

The 2026-11-10 review of the 18 `nixpkgs-fmt`-nonconforming files found no changes inside
`''…''` strings. That finding is specific to that formatter and those files; repeat it for
`nixfmt` before the reformat.

Open question: whether the files inherited from the upstream fork are grandfathered until next
touched. They account for most of the 18.

### 2. `shellcheck -S warning` must be clean

`shellcheck` is already in the user profile and invoked nowhere. Two findings remain repo-wide,
both SC2155 in `hosts/farnsworth/scripts/vm-test-setup.sh`. The cost of adopting this gate is
now close to zero.

### 3. No trailing whitespace; exactly one terminating newline

Violated in roughly 20 files. `nixpkgs-fmt` fixes both for `.nix`; shell files need a separate
check.

### 4. Module argument header: single-line, alphabetical, `...` last

The newest modules already do this; older ones use a leading-comma multi-line header. Converge
when a file is next edited, never as a sweep.

### 5. Hoist `lib` functions into `inherit (lib) …;` at three or more uses

Followed by about 20 files, with about 27 using inline `lib.` only. Same converge-on-edit rule.

## Adopted 2026-12-19

- **libnixf semantic check (`nixf-diagnose`) in `.githooks/pre-commit`.** Same engine as the
  installed `nixd` language server. `nixf-tidy` itself is not packaged in nixpkgs 26.11pre, so
  the packaged wrapper `nixf-diagnose` 0.1.4 is used. Repo-wide it reports 52 diagnostics and
  0 errors: 47 are the module-header argument convention, which the hook filters; the other 5
  (two unused `let` bindings, two empty `with pkgs; [ ... ]` lists, one redundant `builtins.`
  prefix) were fixed the same day. The hook runs on staged `.nix` files, keeps variable lookup
  on, filters `sema-unused-def-lambda-noarg-formal`, and fails on anything else. Cost is about
  one second per commit.
- **`nix-unit` 2.35.1 tests for the pure helper libraries (`tests/ai-agents-lib.nix`,
  `tests/headroom-lib.nix`).** Wired as a `checks` output, so `nix flake check` builds them and
  `scripts/check-config.sh` enforces them without a hook change. The tests encode the mirrors
  and contracts the comments already document: client enum/label/instruction-file consistency,
  skill-path de-duplication, `effectiveServerFor` merge semantics, the `uvx` argument order,
  and the Headroom launcher pin/tuning environment. Module wiring and system configuration stay
  eval-tier; the behavioural jq merge scripts need execution, not evaluation, and are not
  covered here.

## Rejected, with the reason

- **`nixfmt` (formerly packaged as `nixfmt-rfc-style`) or `alejandra`, as a sweep without the
  gate in proposal 1.** Would rewrite all 80 files for no correctness gain. The de facto style
  is already `nixpkgs-fmt`-shaped, and a full rewrite makes every future `git blame` and the
  next upstream-fork merge noise.
- **`statix` and `deadnix`.** Re-measured 2026-12-19. statix 0.6.0 reports 83 findings: 32
  `manual_inherit_from` (contradicts the inline `lib.` style used below three uses), 28
  `repeated_keys` (fires on legal nested attrpaths such as `programs.git.signing.*`), and 23
  style suggestions. deadnix 1.3.2 reports 52 findings, 50 of which are the module-header
  argument convention; with `-l -L` it reports only the two unused `let` bindings fixed on
  2026-12-19. Neither found a defect class eval-time assertions cannot catch. Revisit only if
  that changes.
- **GitHub Actions CI.** The expensive checks need a Darwin runner for the primary host, a Linux
  runner for the others, Determinate Nix, and a `uv`-installed SkillSpector. Substantial setup
  to duplicate what `scripts/update-system.sh` already runs locally. Related: the `$CI` bypass
  guards in `scripts/check-config.sh` and `scripts/check-skills.sh` cannot fire today, since
  there is no CI. Delete or document them rather than building a CI to match.
- **`shfmt`.** Reformats 8 of 10 scripts, and every divergence is redirect or heredoc spacing.
  The four-space indent is the only shell formatting convention worth asserting, and it already
  holds everywhere.
- **A Nix line-length limit.** Legitimate long lines exist: an embedded keymap, skill
  descriptions that must be a single YAML scalar, a long jq filter. A limit would force worse
  code.
- **A repo-wide formatting or argument-order sweep.** Would bury the semantic history of the AI
  layer and conflicts with the rule in `AGENTS.md` about not touching unrelated work. The single
  exception is the one reformat pass proposal 1 requires to become enforceable.
- **A commit-message linter.** The convention is clean across the last 150 commits, and the
  global agent instructions already forbid interactive commit helpers in headless agents.
- **A cap on comment length.** Inverted priority: the long comments carrying upstream issue
  numbers and rejected designs are among the most valuable artifacts in the repo. The standard
  requires them.
- **A documentation-drift linter.** No reliable way to check that prose matches a tree. Kept as
  a review obligation in the standard instead.
- **A rule on import-list ordering.** One list is alphabetical, another is grouped with platform
  directories last. Both are deliberate.

## Known gaps not yet decided

- `--all-systems` is the only path that evaluates the NixOS, WSL and standalone host classes,
  and it does not run from the Darwin host by default. The standard states the gap; closing it
  needs a decision about where that evaluation runs.
- `scripts/check-skills.sh` reports 4 caution warnings across 41 scanned sources under the
  pinned SkillSpector v2.13.4. The highest is `diagnosing-bugs` at MEDIUM/27, one HIGH issue
  categorised System Prompt Leakage / Direct Prompt Extraction, which matched the words
  `show instruction` in a comment describing a `step "<instruction>"` helper in that skill's
  `scripts/hitl-loop.template.sh`. Adopting `--strict` would need a decision on that finding
  and on the three LOW cautions.
- `overlays/` is documented in `README.md` and contains no tracked files.
- `ARCHITECTURE.md` predates the AI-agent layer, the catalog, `flake/`, `packages/`, and the
  `bender` host, and still describes NixOS support as a template to be activated.
