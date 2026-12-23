# Windows modules

The Windows side of a host: Start menu, declared settings, package ownership, and the AI agent files
of Claude Code and Codex, kept in shape by a
deterministic health check. Nix does not run on Windows, so these modules are PowerShell and JSON.
The split mirrors the Nix side: **modules define the mechanism, hosts set the values.**

```
install.ps1                         # entry point: install / update / uninstall (repo root)
scripts/windows-apply.sh            # the same from inside WSL, using the working tree; --check runs read-only
modules/windows/
├── README.md
├── WindowsSetup.psm1               # shared: paths, config overlay, results, notifications
├── Test-WindowsHealth.ps1          # the health check (feature registry), run by the scheduled task
├── startmenu/                      # Start menu categories, junk shortcuts, pins
│   ├── StartMenu.psm1
│   ├── Invoke-StartCategories.ps1  # apply category rules (dry run unless -Apply)
│   ├── Invoke-StartMenuJunk.ps1    # quarantine junk shortcuts (dry run unless -Apply)
│   └── defaults/                   # generic rules every host gets
├── settings/                       # declared registry / app settings
│   └── Settings.psm1
├── packages/                       # one app = one Windows package manager (winget, scoop)
│   ├── Packages.psm1
│   └── defaults/
├── ai/                             # deploys the Nix-built AI bundle as owned files
│   ├── Ai.psm1
│   └── defaults/
└── tests/
    └── Invoke-WindowsTests.ps1     # regression tests (temp copies only), run on 5.1 and 7
hosts/<host>/windows/               # host values, same <feature>/<file>.json layout
```

## Apply

| From | Command |
|---|---|
| Any Windows machine (no checkout) | `irm https://raw.githubusercontent.com/Nickolaus/nix-dotfiles/main/install.ps1 \| iex` |
| WSL on that machine (working tree) | `./scripts/windows-apply.sh` |
| WSL, check only (no install, no system changes; writes `reports\check.json`) | `./scripts/windows-apply.sh --check` |
| A Windows checkout | `.\install.ps1` |
| WSL, automatically (`windowsSetup.applyOnSwitch`, set on bender) | `sudo nixos-rebuild switch --flake .#<host>`, see [On switch](#on-switch) |

`install.ps1` stages the modules and the host config next to `%LOCALAPPDATA%\nix-dotfiles\windows` and
swaps the finished tree in (an interrupted install never leaves a half-updated one),
registers the scheduled task `nix-dotfiles-windows-health`, and applies the declared state once
(`Test-WindowsHealth.ps1 -Fix`). It needs no administrator rights and is idempotent: re-run it to
update.

| Parameter (`windows-apply.sh`) | Effect |
|---|---|
| `-HostName` (`--host`) | host config `hosts/<name>/windows`; default: computer name, lowercased |
| `-Ref` | branch, tag or commit to download (one-liner only); default `main` |
| `-Source` | repository root to install from; default: the checkout `install.ps1` is in, else GitHub |
| `-Rev` | revision label for `install.json` (set by `windows-apply.sh`) |
| `-AiBundle` (built unless `--no-ai`) | AI bundle folder to install (see [AI agents](#ai-agents)); without it the installed bundle stays |
| `-NoTask` (`--no-task`), `-NoApply` (`--no-apply`) | skip the scheduled task / the first `-Fix` run |
| `-AllowDefaults` (`--allow-defaults`) | converge a host without config (module defaults only) |
| `-Uninstall` (`--uninstall`) | remove task and installed files; deployed AI files go to quarantine; state is kept |
| `-Unattended` | what a switch runs (see [On switch](#on-switch)); not for interactive use |

A machine without `hosts/<name>/windows` is installed but never changed: no task, no `-Fix`, unless
`-AllowDefaults`. Pass parameters to the one-liner with
`& ([scriptblock]::Create((irm <url>))) -NoTask`. The one-liner runs whatever `-Ref` points at
without an integrity check, as every `irm | iex` does; pin `-Ref` to a commit if that matters.

| Location | Content |
|---|---|
| `%LOCALAPPDATA%\nix-dotfiles\windows\` | Deployed code, host config, `install.json`, `ai-bundle\`. Replaced on every install: never edit here. |
| `%LOCALAPPDATA%\nix-dotfiles\windows-state\` | Mutable state: `reports\latest.json`, `reports\history.log`, `quarantine\<date_time>\` (one folder per run), `snapshots\`, `ai\` (owned AI files). Override with `NIX_DOTFILES_WINDOWS_STATE`. |

### On switch

On a WSL host with `windowsSetup.applyOnSwitch` (`hosts/shared/windows-setup.nix`; bender sets it),
Home Manager activation runs `install.ps1 -Unattended` (`home/features/windows/apply-on-switch.nix`)
whenever a switch changes what Windows gets: `install.ps1`, `modules/windows` (its tests and this
file included), `hosts/<host>/windows` or the AI bundle's files. A commit or a nixpkgs update that
changes none of them does not run it, and neither does a boot or a restart of the Home Manager unit
with an unchanged generation (the first boot after `nixos-rebuild boot` counts as a switch).
A run that failed or was skipped is tried again when a new generation is activated; repeating the
same switch does nothing, so run `./scripts/windows-apply.sh`. The switch knows only its own runs:
after `windows-apply.sh` the next new generation runs again, but after an install started on Windows
itself (the one-liner, a Windows checkout) it runs only when its inputs change.

- **Only updates.** Nothing installed yet: it warns and changes nothing; the first install is
  `./scripts/windows-apply.sh`. The AI files likewise: the bundle is passed on only when one is
  installed already, so the first AI deployment is also `./scripts/windows-apply.sh` (once).
- **What it deploys** is the generation's copy in the Nix store, which holds the git-tracked files
  only. A dirty tree is deployed as it is, labelled `<rev>-dirty`; files git does not track are not
  deployed. When `windowsSetup.checkout` is at the switched revision, activating a new generation
  lists them in a warning (`untracked, not deployed`). An untracked file alone makes no new generation.
- **Never in the way.** It implies `-NoApply`, waits up to 36 s for a running health check task and
  10 s for the AI lock and then skips, ends itself after 120 s (Linux side: 150 s), and a problem does
  not fail the switch: it is a `windows-apply:` warning and, when PowerShell starts, a toast.
- **Your task choice stays.** A missing (`--no-task`) or disabled task is neither registered nor
  started: the files are updated, but nothing applies them until `./scripts/windows-apply.sh`.
- **Feedback.** It starts `nix-dotfiles-windows-health`, whose `-Fix` deploys the update and whose
  `-Notify` toast reports repairs, failures and new warnings. The output of the switch-time run is in the journal:
  `journalctl -b -t hm-activate-<user>` (on bender `hm-activate-C.Hessel`).
- **Opt out** per host with `windowsSetup.applyOnSwitch = false;` in `hosts/<host>/default.nix`.

## Configuration overlay

Each feature reads `<feature>/<file>.json` from the module `defaults/` and from the host and merges
them recursively (`Merge-WsObject`):

- arrays (on both sides) are appended; strings and numbers are deduplicated, objects are kept as they are
- objects merge key by key; keys are case-insensitive
- scalars and type mismatches: the host value wins
- `"_replace": ["key", ...]` in a host object replaces those keys instead of merging, which is how a
  host removes defaults
- keys starting with `_` are comments

Defaults hold only what every machine needs; opinionated values (which package managers must exist,
which apps go where) belong to the host.

| File | Keys |
|---|---|
| `startmenu/category-rules.json` | category name -> app display names (wildcards). Names follow the Windows UI language. Categories: Productivity, Developer Tools, Utilities & Tools, Games, Entertainment, Music & Audio, Social, Creativity, Information & Reading, Accessibility, Other. |
| `startmenu/junk-rules.json` | `excludeFolders` (top folders never touched), `keep` / `remove` (paths relative to the Programs folder), `pathPatterns`, `namePatterns`, `targetPatterns` (case-insensitive regexes), `webLinksAreJunk`, `autoFix` (classes the scheduled `-Fix` quarantines: `remove`, `path`, `web`, `name`, `target`) |
| `startmenu/desired-pins.json` | `pins`: entries as `Export-StartLayout` reports them |
| `startmenu/health.json` | `minCategorySize`, `allowOther` (apps that may stay in Other), `allowDuplicates` |
| `settings/desired-settings.json` | `settings`: `{ type: "registry", key: "HKCU:\\...", name, value, kind? (default DWord), description }` (repaired by `-Fix`) or `{ type: "json", file, path: "dot.path", value, description }` (files owned by running apps: reported only) |
| `packages/packages.json` | `expectedManagers` (`winget`, `scoop`; must be readable), `aliases` (normalized key -> key), `allowMultiple` (keys allowed under two managers) |
| `ai/ai.json` | `requireBundle` (missing bundle is FAIL, not SKIP), `collision` (`warn` or `quarantine`), `skipTargets` (bundled clients not deployed here), `claudeMcp` (register Claude Code MCP servers, default `false`). What the bundle contains is decided in Nix, see [AI agents](#ai-agents) |

## Health check

`Test-WindowsHealth.ps1` exits 1 on any FAIL. A feature that throws becomes the FAIL check `error`;
the report is written in every case (atomically; a corrupt previous report is ignored). `-Only
<feature>` runs a subset, `-HostName` picks the host config when run from a checkout, `-ReportName`
writes `reports\<name>.json` instead of `latest.json` (only `latest` appends to `history.log`).
The scheduled task runs it at logon and weekly (Sunday 12:00; a missed run starts at the next
opportunity) with `-Fix -Notify -Quiet`, at normal rights. It notifies on a FAIL, on a repair, or
when the set of warnings changed since the last run.

| Check | Level | Meaning | `-Fix` |
|---|---|---|---|
| `host-config` | WARN | no host config: only module defaults apply (also catches a mistyped `--host`) | -- |
| `rule-overlap` | FAIL | an app matches rules of two categories; it is left alone instead of flip-flopping | -- |
| `categories` | FAIL | an app's category differs from the rules | applied |
| `stale-rules` | WARN | a rule matches no installed app | -- |
| `start-layout` | FAIL | `Export-StartLayout` failed or did not answer within 30 s (restart `StartMenuExperienceHost`); `junk*`, `pinned-links` and `pins` are skipped then | -- |
| `junk` | FAIL | junk shortcut present | quarantines the `autoFix` classes; the rest needs a reviewed `Invoke-StartMenuJunk.ps1 -Apply` |
| `junk-admin` | WARN | all-users junk; needs an elevated `Invoke-StartMenuJunk.ps1 -Apply` | -- |
| `junk-pinned` | WARN | junk shortcut is pinned; never moved, because that would break the pin | -- |
| `broken` | FAIL | shortcut target missing | -- |
| `pinned-links` | FAIL | a pinned `.lnk` no longer exists | -- |
| `pins` | FAIL | pinned set differs from `desired-pins.json` (Start drops pins silently) | -- |
| `uncategorized` | WARN | visible app in Other without a rule (usually a new install) | -- |
| `thin` | WARN | category below `minCategorySize`; Windows hides it | -- |
| `duplicates` | WARN | same display name for different apps | -- |
| `settings` | FAIL | setting differs from `desired-settings.json` (type-strict) | registry entries |
| `pkg-coverage` | FAIL | an expected package manager could not be read: the package check would be blind | -- |
| `packages` | FAIL | an app is managed by more than one package manager | -- |
| `ai-bundle` | FAIL | AI bundle missing or invalid while files are owned or `requireBundle` is set (else SKIP) | -- |
| `ai-bundle-stale` | WARN | the bundle was built from another revision than the installed modules | -- |
| `ai-mcp-tools` | WARN | a program the deployed MCP servers start (`npx`, `uvx`) is not on PATH | -- |
| `ai-files` | FAIL | an owned AI file is missing, differs, or is no longer in the bundle | copies from the bundle; replaced and pruned files go to quarantine |
| `ai-claude-mcp` | FAIL | the MCP servers this module registered (its sidecar, not a live query) differ from the bundle (only with `claudeMcp`) | `claude mcp add-json` / `remove`, never while Claude Code runs |
| `ai-collision` | WARN | a managed path or MCP name is held by something this module does not own (junction, own skill, extra file) | left alone; `collision: quarantine` moves unmanaged real files aside where the bundle has a file or folder of that name, never junctions or extra files |
| `error` | FAIL | a feature check crashed (message and location in the report) | -- |

## Workflows

- **AI files changed in Nix** (skills, instructions, MCP servers): `./scripts/windows-apply.sh` builds
  `.#windows-ai-bundle-<host>` and installs it; `--check` compares the profile with a fresh build
  without changing anything. With `windowsSetup.applyOnSwitch` the switch does the same once the AI
  bundle is installed ([On switch](#on-switch)).
- **`ai-collision` lists a path:** something not deployed by this module holds it (an Orca skill
  junction, a hand-made skill). Rename one of them, or set `collision: quarantine` in
  `hosts/<host>/windows/ai/ai.json` to move a real file or folder aside (junctions are never touched).
- **An AI file was edited in the profile:** `-Fix` restores it; the edited copy is in
  `quarantine\<date_time>\ai\`.
- **New app shows up under `uncategorized`:** add its display name to
  `hosts/<host>/windows/startmenu/category-rules.json`, then re-install.
- **`junk` lists a shortcut:** review it; either `Invoke-StartMenuJunk.ps1 -Apply` (moves it to
  quarantine, restorable) or add it to `keep`. Add recurring installer junk to `remove`, which the
  scheduled run handles itself.
- **All-users junk (`junk-admin`):** run `Invoke-StartMenuJunk.ps1 -Apply` elevated **from the
  repository checkout**, never from the installed copy: any normal-rights process can rewrite files
  under `%LOCALAPPDATA%`, so elevating them is a privilege escalation path.
- **Pins changed on purpose:** `Test-WindowsHealth.ps1 -SnapshotPins` writes the current pins to the
  state folder; copy that file to `hosts/<host>/windows/startmenu/desired-pins.json`, commit, re-install.
- **A new Windows machine:** create `hosts/<computername>/windows/` with only what differs from the
  defaults (at least `packages/packages.json` with `expectedManagers`), then run the one-liner.
- **A new feature:** add `<feature>/<Feature>.psm1` with a `Get-<Feature>Health` function that returns
  `New-WsResult` objects, optional `defaults/`, and one line in the feature registry at the top of
  `Test-WindowsHealth.ps1`; document its checks here.

## AI agents

The AI agent setup (global instructions, skills, MCP servers) is declared once in Nix for every
host. For a WSL host with `aiAgents.windows.enable` (`hosts/shared/ai-agents-windows.nix`), the flake
also renders it for native Windows: `nix build .#windows-ai-bundle-<host>`
(`home/features/ai/windows-bundle.nix`, packaged by `flake/windows-ai-bundle.nix`). The
bundle holds real files only:

| Bundle path | Deployed to (`%USERPROFILE%`) | Source |
|---|---|---|
| `home/.claude/CLAUDE.md` | Claude Code user memory | `agentInstructions.windowsText`: sections whose `platforms` include `windows` |
| `home/.claude/skills/<name>/` | Claude Code personal skills | catalog skills whose `platforms` include `windows` |
| `home/.codex/AGENTS.md` | Codex global instructions | same text as `CLAUDE.md` |
| `home/.codex/managed_config.toml` | Codex managed config (overrides `config.toml` keys) | MCP servers, `shell_environment_policy`, `commit_attribution` |
| `home/.agents/skills/<name>/` | Codex user skills | as for Claude Code |
| `claude/mcp/<name>.json` | `claude mcp add-json --scope user` (only with `claudeMcp`) | MCP servers |
| `manifest.json` | -- | owned roots per client, MCP names, repository and input revisions |

What goes in is decided in Nix: `aiAgents.windows.targets` (default Claude Code and Codex),
`platforms` on MCP servers, skills and instruction sections (`hosts/shared/ai-agents.nix`,
`hosts/shared/ai-agent-catalog.nix`, `home/features/ai/agent-instructions.nix`; assertions keep
Linux-only tools such as hooks, RTK, Graphify, codebase-memory and store paths out). MCP servers are
launched with `cmd /c npx -y <pkg>@<version>` and `uvx`; servers that need a token (GitHub) are not in
the bundle yet. Codex talks to OpenAI directly (no proxy base URL). Building the bundle scans it
(`scanScript` in `windows-bundle.nix`), so `windows-apply.sh` and `nix flake check` cannot get an
unscanned one: store paths, `/run/` paths, token patterns (including `github_pat_`), symlinks, the
Linux-only denylist, and names Windows cannot hold (reserved characters, trailing dot or space,
`CON`/`NUL`/`COM1`-style device names, paths differing only in case) fail the build.
`install.ps1` copies it into the staged install tree, verifies every file's hash against the source,
and swaps the whole tree in by rename (robocopy `/MIR` would skip a changed file of unchanged size: every store file has
the same mtime).

`Ai.psm1` copies the bundle's `home/` byte-exact and records every root it wrote in
`windows-state\ai\state.json`; only those are ever replaced, pruned or uninstalled, and always to
`quarantine\<date_time>\ai\`. Pruning or uninstalling a folder root moves only the files it deployed:
files you added inside stay where they are, with the folders that hold them. The state is written
before the first copy, so a killed run is resumed, not reported as a collision. A corrupt
`state.json` is kept as `state.json.corrupt-<date_time>` and ownership is rebuilt from identical
content; one that cannot be read stops the run. Runs that change files take turns
(`windows-state\ai\lock`, up to two minutes). `-Uninstall` keeps the installed copy and fails while
anything owned is left, so it can be run again. It never writes
`settings.json`, `config.toml`, `hooks.json`, `.claude.json` or anything it does not own: an existing
file or folder at a managed path is a collision (WARN), identical content is adopted, and junctions
or symbolic links (Orca skills) are never entered or moved, at a root or anywhere below it. A root
that fails (a locked file) is reported as `ai-files` FAIL and stays owned; the others are still
handled. Claude Code MCP servers go through the `claude` CLI only with `claudeMcp: true`; the sidecar
`windows-state\ai\claude-mcp.json` lists what it added, and nothing changes while Claude Code runs
(any `claude.exe` except the Claude desktop app, including the desktop app's own Claude Code
sessions, or `node` running the npm package). An npm `claude.cmd` shim is bypassed for its package
entry, because `cmd.exe` would mangle the JSON argument. Environment overrides for tests:
`NIX_DOTFILES_WINDOWS_AI_HOME` (profile root), `NIX_DOTFILES_WINDOWS_AI_BUNDLE`,
`NIX_DOTFILES_WINDOWS_AI_CLAUDE` (CLI path), `NIX_DOTFILES_WINDOWS_AI_CLAUDE_PROCESS` (process name
that counts as a running Claude Code), `NIX_DOTFILES_WINDOWS_INSTALL` (install root; disables
scheduled-task changes), and only together with it `NIX_DOTFILES_WINDOWS_TASK_HOOK` (a script that
stands in for the scheduled task in `-Unattended`) and `NIX_DOTFILES_WINDOWS_UNATTENDED_TIMEOUT`
(its deadline in seconds).

## Conventions

- Runs on Windows PowerShell 5.1 (the scheduled task) and PowerShell 7. Keep `.ps1`/`.psm1` files
  ASCII: Windows PowerShell 5.1 reads files without a BOM in the ANSI code page
  ([about_Character_Encoding](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_character_encoding)).
  JSON is UTF-8 and always read with `-Encoding UTF8`. The pre-commit hook enforces ASCII.
- Before committing, run `tests\Invoke-WindowsTests.ps1` on both shells (`powershell.exe -File` and
  `pwsh -File`); it works on temporary copies and a throwaway HKCU key, and exits with the number
  of failed assertions.
- Registry settings compare in the declared `kind` (value and value kind); DWORDs are unsigned.
- Dry run by default; changes need `-Apply` or `-Fix`. Unattended runs fix only safe classes.
- A check that cannot measure must fail (`pkg-coverage`, `error`), never pass silently.
- Moving shortcuts goes to quarantine, never deletion.

## Limits

- Windows has no supported API to pin, unpin, or create pin folders: pins are arranged by hand and
  only checked. The only supported route, the `ConfigureStartPins` policy, applies once and does not
  support folders ([Customize the Start layout](https://learn.microsoft.com/en-us/windows/configuration/start/layout)).
- Start menu categories use an undocumented registry interface
  (`HKCU\...\Start\TileProperties\<id>\Category`). The ID mapping comes from
  [windows-start-menu-category-editor](https://github.com/bmcleod/windows-start-menu-category-editor),
  checked against values Windows wrote itself; re-check after Windows feature updates.
- Observed, not documented: a category with fewer than three apps is not shown (its apps appear
  under Other); `conhost.exe --headless` runs the task without a console window; toasts are shown
  under the AppUserModelID Windows registers for Windows PowerShell (Windows 11 26H2).
- `-Ref` downloads use GitHub's source-archive endpoint, which accepts branches, tags and commits
  ([Downloading source code archives](https://docs.github.com/en/repositories/working-with-files/using-files/downloading-source-code-archives)).
  Windows git refuses a `\\wsl.localhost` checkout owned by another user
  ([safe.directory](https://git-scm.com/docs/git-config#Documentation/git-config.txt-safedirectory)),
  so `windows-apply.sh` passes the revision with `-Rev`.
- Never move a pinned shortcut: pins reference the `.lnk` path.
- Observed, not documented: `Export-StartLayout` has no timeout and once hung every caller until
  `StartMenuExperienceHost` was restarted, so it runs in a child process that is killed after 30 s
  (`start-layout`).
- Observed, not documented: right after `StartMenuExperienceHost` restarts (the `categories` fix
  restarts it), `Export-StartLayout` fails with "Element not found", so the health check reads the
  pins before that fix.
- Observed, not documented: ending the Linux side of a WSL interop call (`timeout`, TERM or KILL)
  ends the Windows `powershell.exe` too; `install.ps1 -Unattended` still has its own deadline, which
  also ends the processes it started (`taskkill /T`). `powershell.exe` starts through interop
  without `WSL_INTEROP` in its environment (`env -i`, as in the Home Manager system unit); from the
  system unit itself that is first exercised by a real switch, so the step probes it before it runs.
  `/bin/wslpath` is NixOS-WSL's link to `/init` (`wsl.extraBin` in NixOS-WSL `modules/wsl-distro.nix`).
- Observed, not documented: the Windows environment of an interop call comes from the `wsl.exe`
  that started the session (or the VM). Started from PowerShell 7, it carries PowerShell 7's
  `PSModulePath`, and Windows PowerShell 5.1 then has no `Get-FileHash`, so `install.ps1` fails. The
  switch-time run and `./scripts/windows-apply.sh` both clear `PSModulePath` through `WSLENV`.
- AI paths follow the vendors' documentation: Claude Code reads `~/.claude` as
  `%USERPROFILE%\.claude` on Windows, user memory from `~/.claude/CLAUDE.md`, personal skills from
  `~/.claude/skills/<name>/SKILL.md`, and keeps user-scope MCP servers in `~/.claude.json`, managed
  through `claude mcp add-json` / `claude mcp remove`
  ([settings](https://code.claude.com/docs/en/settings), [skills](https://code.claude.com/docs/en/skills),
  [MCP](https://code.claude.com/docs/en/mcp)). Hooks run in Git Bash on Windows, so the Linux hook
  set is not ported ([hooks](https://code.claude.com/docs/en/hooks)). Codex reads
  `~/.codex/managed_config.toml` over `config.toml`
  ([managed configuration](https://learn.chatgpt.com/docs/enterprise/managed-configuration); the page
  calls it the "legacy device-managed" mechanism and recommends Agent security Defaults for
  cloud-managed starting values, checked 2026-12-22), global
  instructions from `~/.codex/AGENTS.md` up to `project_doc_max_bytes` (32 KiB; asserted in Nix)
  ([AGENTS.md](https://learn.chatgpt.com/docs/agent-configuration/agents-md)) and user skills from
  `~/.agents/skills` ([skills](https://learn.chatgpt.com/docs/build-skills)).
- Observed, not documented: the Claude desktop app's executable is also `claude.exe` (file version
  ProductName `Claude`, under `WindowsApps\Claude_*`), Claude Code's is `Claude Code`; `claude mcp get`
  has no `--scope` option (Claude Code 2.1.351), so it runs in the state folder, where no project or
  local server can match.
- Not documented by either vendor: launching `npx` through `cmd /c` (npm installs it as a `.cmd`
  shim, which needs a shell to start); `cmd /c npx` checked with npm 11 on Windows 11.
- `CLAUDE.md` is owned like every other file: notes Claude Code writes into it are replaced by the
  next `-Fix` (the previous version is in quarantine), just as the read-only link on Linux allows
  none. Put personal notes in a project `CLAUDE.md` instead.
- The bundle is only built in WSL; the GitHub one-liner keeps the installed bundle and warns.
  `windows-ai-bundle-<host>` is a copy of a revision-free content derivation plus `repoRev` in
  `manifest.json` (`home/features/ai/windows-bundle.nix`), so the switch-time run can be keyed on
  the content only.
