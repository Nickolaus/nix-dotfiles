# Windows side of bender -- design

Status: proposed, 2026-12-22. Implementation lands in follow-up PRs; nothing here changes evaluation.

## Overview

`bender` declares the NixOS-WSL half of one physical machine. The Windows half -- Start menu,
Windows package managers, launcher settings -- is today managed by a separate local PowerShell
project outside this repository. This note proposes bringing that Windows half into this
repository as part of the `bender` host, and defines how the two halves know about each other.

Each decision below states the repository fact, the inference drawn from it, and the upstream
behavior it rests on (DOC-9, DOC-10).

## Goals

- One source of truth per physical machine: `bender` describes both halves.
- The Windows side can read declared facts about the WSL side (distros, tools provided there)
  instead of guessing them.
- A deterministic Windows fitness function keeps the Windows half from drifting, the way
  evaluation and gates keep the Nix half honest.
- No new privilege path from WSL into Windows.

## Non-goals

- Managing Windows from Nix. Nix does not run on Windows; the Windows side stays PowerShell and
  JSON, built and shipped by Nix but executed by Windows.
- Windows secrets (Wi-Fi keys, tokens). sops-nix does not run on Windows, and materializing
  decrypted secrets onto the Windows filesystem would break SEC-1. Out of scope.
- Start menu pinning. Windows offers no supported API to pin, unpin, or create pin folders; the
  fitness function detects pin drift but does not repair it.

## Context

### What exists today (outside this repository)

A local PowerShell project, `startmenu/`, implementing declare -> test -> fix:

- `config/*.json` -- declared state: Start menu category rules, junk-shortcut rules, desired pins,
  desired settings, and a package ownership policy ("one app, one Windows package manager":
  winget for GUI apps, scoop for CLI and developer tools, chocolatey retired).
- `Test-StartMenuHealth.ps1` -- a deterministic fitness function. FAIL checks: categories, junk,
  broken shortcuts, pinned links, pins, settings, packages, package-manager coverage. WARN checks:
  uncategorized apps, categories below the three-app display threshold, duplicates. `-Fix`
  repairs only the safe classes; exit code 1 on any FAIL.
- A scheduled task runs it at logon and weekly, with catch-up when a run was missed, at normal
  (Limited) rights.

The package checks exist because of a measured failure: the same apps were installed through both
scoop and winget, and the scoop copies went stale for months because several scoop bucket clones
had corrupt git indexes. The policy and the coverage check are the guard against a repeat.

### Measured overlap between the two halves (2026-12-22)

Comparing the Windows package inventory with the evaluated `bender` package sets:

| Overlap | Windows side | WSL side |
|---|---|---|
| CLI and runtimes | scoop: docker, ffmpeg, fzf, go, mise, nodejs, python, uv, a JDK, coreutils | `home.packages` / `environment.systemPackages` |
| Developer apps | scoop: phpstorm; winget: Git, GitHub CLI, Claude Code | `home.packages` |
| Desktop apps | winget: Firefox; Store: Spotify | `home/features/linux/packages.nix` (firefox, phpstorm, code-cursor, slack, obsidian, spotify, keepassxc) |
| Docker | scoop `docker` | Nix `docker`, plus `wsl.docker-desktop.enable` in `hosts/bender/default.nix` |
| Node version managers | scoop `nodejs` and `volta` both on `PATH`, `mise` installed | -- |

These are point-in-time numbers and belong here, not in `CODING_STANDARDS.md` (§9).

## Decisions

### D1. Placement: one repository, Windows files under the host

**Repo fact.** Host-specific non-Nix material already lives under its host:
`hosts/farnsworth/scripts/` and `hosts/farnsworth/docs/`. `ARCHITECTURE.md` isolates
machine-specific customization in `hosts/`. INV-3 says to derive a mirror rather than duplicate it.

**Inference.** A second repository would be a duplicated description of the same machine that
drifts. The Windows files belong to `bender`, and the Nix code that builds and describes them is a
Home Manager feature.

**Decision.**

- `hosts/bender/windows/` -- the PowerShell and JSON payload (`startmenu/`, later `packages/`),
  plus `Sync-WindowsSetup.ps1` (D2).
- `home/features/windows/default.nix` -- the Nix side: an option namespace with `cfg` (ARCH-3),
  the WSL facts contract (D3), and the bundle (D2).

**Gating.** `home/features/default.nix` imports every platform folder unconditionally, so the
feature is evaluated on every host. `home/bender.nix` is also reused by the standalone
`homeConfigurations."C.Hessel"` (`mkWslHome`), and `isLinux` cannot tell WSL from `farnsworth`.
The feature therefore derives `enable` from `osConfig.wsl.enable or false`, taking
`osConfig ? { }` (ARCH-1, PLAT-1). It must stay inert on `zoidberg`, `farnsworth`, and the
standalone profile.

### D2. Deployment: Windows pulls a built bundle into an admin-owned directory

**Repo fact.** Home Manager links managed files into `/nix/store`. On `bender`, Home Manager runs
as a NixOS module, so activation happens in `home-manager-C.Hessel.service` on
`nixos-rebuild switch` and at WSL boot, not through a `home-manager switch` command.
`hosts/bender/default.nix` forces `security.sudo.wheelNeedsPassword` so that an unattended
process inside the VM cannot escalate silently.

**Upstream.** A symlink created from WSL on a Windows drive is a Linux-format link that Windows
cannot follow, so anything Windows reads must be a real file. Windows interop (`cmd.exe`,
`wslpath`) is unreliable inside systemd services, so activation must not call into Windows.

**Inference.** Pushing files into `/mnt/c` from activation would need real copies, its own
cleanup on disable (STATE-4), and no Windows calls. Worse, it would let any process in WSL,
including every AI agent, rewrite scripts that Windows later executes, which undercuts the sudo
decision above.

**Decision.**

1. Nix builds `packages.x86_64-linux.windows-bundle`: the contents of `hosts/bender/windows/`,
   the generated `wsl-facts.json` (D3), and `bundle.json` holding `{ rev, schemaVersion }`, where
   `rev` is `self.rev or self.dirtyRev`. No timestamps, so the bundle is reproducible.
2. `hosts/bender/windows/Sync-WindowsSetup.ps1` runs on Windows, explicitly and elevated, like
   `scripts/update-system.sh` (ACT-2). It builds the bundle through
   `wsl -d NixOS --exec nix build --no-link --print-out-paths <flake>#windows-bundle`, mirrors
   the store path from `\\wsl.localhost` into `C:\ProgramData\windows-setup\` with
   `robocopy /MIR`, sets the ACL (Administrators and SYSTEM full control, Users read and
   execute), and re-registers the scheduled task at that stable path.
3. Mutable state -- reports, quarantined shortcuts, pin snapshots -- lives in
   `%LOCALAPPDATA%\WindowsSetup\`, never in the deployed tree. A pin snapshot is printed for a
   deliberate copy back into the repository, so a redeploy cannot overwrite it.
4. The fitness function warns when `bundle.json.rev` is older than a threshold, which covers
   long periods without starting WSL. The scheduled task itself never needs WSL running.

**Rejected.** A Windows-side clone with sparse checkout is a second working tree that drifts.
Running from `\\wsl.localhost` directly forces WSL to start at logon and executes code from a
WSL-writable path.

### D3. Contract: `wsl-facts.json`, generated by Nix

**Repo fact.** INV-3 applies here: the Windows side must read the WSL side's declarations, not
re-declare them. `flake/ai-agent-sources.nix` is the precedent for a typed, curated registry.
Taking every `pname` from the evaluated package lists produces noise such as wrapped Python
environments and generated session scripts.

**Decision.** `builtins.toJSON` into `pkgs.writeText`. `toJSON` sorts attribute names, so the
output is deterministic. Schema:

```text
schemaVersion, generator { flake, rev },
host = "bender", linuxUser = "C.Hessel", windowsUser = <declared option>,
distros   { NixOS  = { managed = "nix-dotfiles#bender"; };
            Arch   = { managed = false; };
            Ubuntu = { managed = false; }; },
wslInterop { appendWindowsPath = <from osConfig.wsl.wslConf> },
tools        { <canonicalKey> = { side = "wsl"; package = "<attr>"; bins = [ ... ]; }; },
crossBoundary { allow = { <canonicalKey> = { reason = "..."; since = "YYYY-MM-DD"; }; }; }
```

- `tools` is a curated attrset whose entries point at real packages; it is not scraped.
- An eval-time assertion (INV-1) fails when an allow-list key has no `tools` entry, so stale
  allow-list entries break the build instead of hiding.
- The Windows user name is a declared option and never a literal in PowerShell; scripts use
  `$env:USERPROFILE`.
- On Windows, distros are read from `HKCU\Software\Microsoft\Windows\CurrentVersion\Lxss`, not
  from `wsl -l`, which starts WSL and prints UTF-16. An installed distro missing from `distros`
  is a FAIL.

### D4. Tool placement rule: one provider per tool and side, overlap only with a declared user

"One tool, one side" is too blunt: Git is needed on Windows for IDEs, GitHub Desktop, and Git
Credential Manager, and inside WSL for everything else. The rules:

1. Every tool has exactly one provider per side. A tool may exist on both sides only with a
   `crossBoundary.allow` entry naming the user on each side, with a date and a reason, in the §7
   deviation style. Expected entries: git, gh, claude-code, and the docker CLI that Docker
   Desktop installs itself.
2. At most one version manager per runtime per side. The check resolves executables on `PATH`
   (`Get-Command -All`) instead of comparing package names, because names differ between
   managers: scoop `nodejs` and `volta` both providing `node` is invisible to a name check.
3. Desktop applications belong to Windows on `bender`. `home/features/linux/default.nix` gates
   only the Wayland stack on `desktop`; the WSLg copies in `home/features/linux/packages.nix` are
   installed with `desktop = false`. They move behind `desktop` or a bender-specific flag, unless
   a WSLg use is declared.
4. The Windows `PATH` must not silently stand in for a WSL tool. `/etc/wsl.conf` sets
   `appendWindowsPath=true`, so removing a tool from Nix makes WSL fall back to the Windows
   `.exe` without notice. Either set `wsl.wslConf.interop.appendWindowsPath = false` with a short
   explicit allow list (VS Code, Explorer), or add the equivalent check on the WSL side. Open
   question Q2.

### D5. Privilege: the scheduled task runs at Limited

Only quarantining junk shortcuts in the all-users Start menu needs administrator rights. The task
runs at normal rights and reports those items as WARN, to be fixed in an elevated shell. Running
the fitness function elevated from a user-writable directory would let any non-elevated process
escalate at the next logon. The unmanaged project already made this change on 2026-12-22.

### D6. Public repository

The repository is public and already describes the other hosts' hardware and software. The
Windows inventory -- installed applications, vendors, backup locations -- adds nothing of a
different kind. Accepted. SEC-1 still applies without change: no credentials, tokens, or
identifiers that are not needed.

## Changes this design requires in the implementation PRs

- `ARCHITECTURE.md` -- the new `hosts/bender/windows/` directory and `home/features/windows/`
  feature, and a Windows row under Platform Support (DOC-8).
- `CODING_STANDARDS.md` §2 -- extend the scope to `.ps1` and the Windows JSON, or exclude them
  explicitly. A new rule follows §9.
- `AGENTS.md` -- a carve-out: the Windows payload is PowerShell and JSON by design, so "use
  Nix/Home Manager for declarative packages" does not apply to it.
- `.githooks/pre-commit` -- parse staged `.ps1` files with
  `[System.Management.Automation.Language.Parser]::ParseFile` via nixpkgs `powershell`, and
  `jq empty` staged JSON. PSScriptAnalyzer and Pester need PowerShell Gallery modules, so they
  run only in `scripts/check-config.sh` and are skipped with a message when absent. Only pure
  logic (junk classification, name normalization) is testable on Linux; Start menu, registry, and
  COM code is Windows-only.
- Commits follow GIT-1: single-line Conventional Commits, no body, no trailers.

## Open questions

- **Q1.** Does an elevated `wsl.exe` and `\\wsl.localhost` reach the same distro instance as the
  user session? Test in rollout step 4 before relying on D2.
- **Q2.** `appendWindowsPath`: turn it off with an allow list, or keep it and check from the WSL
  side?
- **Q3.** Arch (scoop `archwsl`) and Ubuntu (winget `Canonical.Ubuntu`) are unmanaged. Declare them
  `managed = false`, remove them, or point the standalone `homeConfigurations."C.Hessel"` at one of
  them?
- **Q4.** `bender-aarch64` (`mkWslSystem "aarch64-linux"`) would also build the bundle. Scope the
  bundle to `x86_64-linux`, or accept it?
- **Q5.** Docker exists three times. Which provider owns the docker CLI on each side?

## Rollout

1. This note.
2. Import `startmenu/` into `hosts/bender/windows/startmenu/` unchanged in behavior, with mutable
   state moved to `%LOCALAPPDATA%\WindowsSetup\` and no hardcoded user paths. Docs and hook
   changes from the list above.
3. `home/features/windows/`: options, the `tools` registry and `crossBoundary.allow` with
   assertions, `wsl-facts.json`, and `packages.x86_64-linux.windows-bundle`. Validate with
   `./scripts/check-config.sh --all-systems` from WSL and say so in the PR (DOC-3).
4. `Sync-WindowsSetup.ps1`: build, mirror to `C:\ProgramData\windows-setup\`, set the ACL,
   re-register the task at Limited. Answers Q1.
5. The cross-boundary check (D4), then resolve the measured overlaps one decision at a time.
6. The WSL-side decisions: Q2 and the WSLg desktop applications (D4 rule 3).
7. Later: generate a WinGet Configuration file from a Nix-declared Windows package list, mirroring
   the Darwin Homebrew ownership model, applied only in the explicit update workflow (ACT-1,
   ACT-2), never at activation. Start menu work stays in PowerShell; there is no DSC resource for
   it.

## Sources

- [Why Windows can't follow WSL symlinks](https://blog.trailofbits.com/2024/02/12/why-windows-cant-follow-wsl-symlinks/) -- Trail of Bits.
- [Working across Windows and Linux file systems](https://learn.microsoft.com/en-us/windows/wsl/filesystems) -- Microsoft Learn.
- [Advanced settings configuration in WSL (`wsl.conf`, `appendWindowsPath`)](https://learn.microsoft.com/windows/wsl/wsl-config) -- Microsoft Learn.
- [NixOS-WSL options](https://nix-community.github.io/NixOS-WSL/options.html) -- `wsl.wslConf`, `wsl.docker-desktop`.
- [WSL issue #6170](https://github.com/microsoft/WSL/issues/6170) and [#10812](https://github.com/microsoft/WSL/issues/10812) -- interop inside systemd services.
- [Home Manager manual](https://nix-community.github.io/home-manager/) -- `home.file` and activation.
- [WinGet Configuration](https://learn.microsoft.com/windows/package-manager/configuration) -- Microsoft Learn.
- [Customize the Start layout](https://learn.microsoft.com/en-us/windows/configuration/start/layout) -- no supported pin-folder API.
