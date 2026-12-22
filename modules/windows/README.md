# Windows modules

The Windows side of a host: Start menu, declared settings, and package ownership, kept in shape by a
deterministic health check. Nix does not run on Windows, so these modules are PowerShell and JSON.
The split mirrors the Nix side: **modules define the mechanism, hosts set the values.**

```
install.ps1                         # entry point: install / update / uninstall (repo root)
scripts/windows-apply.sh            # the same from inside WSL, using the working tree
modules/windows/
├── WindowsSetup.psm1               # shared: paths, config overlay, results, notifications
├── Test-WindowsHealth.ps1          # the health check (all features), run by the scheduled task
├── startmenu/                      # Start menu categories, junk shortcuts, pins
│   ├── StartMenu.psm1
│   ├── Invoke-StartCategories.ps1  # apply category rules (dry run unless -Apply)
│   ├── Invoke-StartMenuJunk.ps1    # quarantine junk shortcuts (dry run unless -Apply)
│   └── defaults/                   # generic rules every host gets
├── settings/                       # declared registry / app settings
│   └── Settings.psm1
└── packages/                       # one app = one Windows package manager
    ├── Packages.psm1
    └── defaults/
hosts/<host>/windows/               # host values, same <feature>/<file>.json layout
```

## Apply

| From | Command |
|---|---|
| Any Windows machine (no checkout) | `irm https://raw.githubusercontent.com/Nickolaus/nix-dotfiles/main/install.ps1 \| iex` |
| WSL on that machine (working tree) | `./scripts/windows-apply.sh` |
| A Windows checkout | `.\install.ps1` |

The host config is chosen by computer name (`hosts/<name>/windows`, lowercased); override with
`-HostName` / `--host`. Pass parameters to the one-liner with
`& ([scriptblock]::Create((irm <url>))) -NoTask`.

`install.ps1` mirrors the modules and the host config to `%LOCALAPPDATA%\nix-dotfiles\windows`,
registers the scheduled task `nix-dotfiles-windows-health`, and applies the declared state once
(`Test-WindowsHealth.ps1 -Fix`). It needs no administrator rights and is idempotent: re-run it to
update. `-NoTask`, `-NoApply`, and `-Uninstall` do what they say.

| Location | Content |
|---|---|
| `%LOCALAPPDATA%\nix-dotfiles\windows\` | Deployed code and host config. Replaced on every install: never edit here. |
| `%LOCALAPPDATA%\nix-dotfiles\windows-state\` | Mutable state: `reports\latest.json`, `reports\history.log`, `quarantine\<date>\`, `snapshots\`. |

## Configuration overlay

Each feature reads `<feature>/<file>.json` from the module `defaults/` and from the host, and merges
them: arrays are appended (duplicates dropped), objects merge one level deep, scalars from the host
win. So a host adds to the generic junk patterns instead of copying them.

| File | Feature | Content |
|---|---|---|
| `startmenu/category-rules.json` | startmenu | category -> app display names (wildcards). Names follow the Windows UI language. |
| `startmenu/junk-rules.json` | startmenu | patterns, `keep` and `remove` lists for shortcuts in the Start menu folders |
| `startmenu/desired-pins.json` | startmenu | `{ "pins": [...] }` as Export-StartLayout reports them |
| `startmenu/health.json` | startmenu | `minCategorySize`, `allowOther`, `allowDuplicates` |
| `settings/desired-settings.json` | settings | `registry` entries (repaired) and `json` entries in app-owned files (reported) |
| `packages/packages.json` | packages | ownership policy, `expectedManagers`, `deprecatedManagers`, `aliases`, `allowMultiple` |

## Health check

`Test-WindowsHealth.ps1` exits 1 on any FAIL. The scheduled task runs it at logon and weekly
(Sunday 12:00; a missed run starts at the next opportunity) with `-Fix -Notify -Quiet`, at normal
rights, and shows a notification only when something needs attention.

| Check | Level | Meaning | `-Fix` |
|---|---|---|---|
| `categories` | FAIL | an app's category differs from the rules | applied |
| `stale-rules` | WARN | a rule matches no installed app | -- |
| `junk` | FAIL | junk shortcut present | quarantined |
| `junk-admin` | WARN | all-users junk; needs `Invoke-StartMenuJunk.ps1 -Apply` in an elevated shell | -- |
| `broken` | FAIL | shortcut target missing | -- |
| `pinned-links` | FAIL | a pinned `.lnk` no longer exists | -- |
| `pins` | FAIL | pinned set differs from `desired-pins.json` (Start drops pins silently) | -- |
| `uncategorized` | WARN | visible app in Other without a rule (usually a new install) | -- |
| `thin` | WARN | category below `minCategorySize`; Windows hides it | -- |
| `duplicates` | WARN | same display name for different apps | -- |
| `settings` | FAIL | setting differs from `desired-settings.json` | registry entries |
| `pkg-coverage` | FAIL | an expected package manager could not be read: the package checks would be blind | -- |
| `packages` | FAIL | an app is managed by more than one package manager | -- |
| `pkg-deprecated` | WARN | a package is still managed by a deprecated manager | -- |

## Workflows

- **New app shows up under `uncategorized`:** add its display name to
  `hosts/<host>/windows/startmenu/category-rules.json`, then re-install.
- **Pins changed on purpose:** `Test-WindowsHealth.ps1 -SnapshotPins` writes the current pins to the
  state folder; copy that file to `hosts/<host>/windows/startmenu/desired-pins.json`, commit, re-install.
  The snapshot never writes into the deployed tree, so a re-install cannot overwrite it.
- **A new Windows machine:** create `hosts/<computername>/windows/` with only what differs from the
  defaults, then run the one-liner.

## Conventions

- Runs on Windows PowerShell 5.1 (the scheduled task) and PowerShell 7. Keep `.ps1`/`.psm1` files
  ASCII: Windows PowerShell 5.1 reads BOM-less scripts as ANSI. JSON is UTF-8 and always read with
  `-Encoding UTF8`.
- Dry run by default; changes need `-Apply` or `-Fix`. Only safe classes are auto-fixed.
- A check that cannot measure must fail (`pkg-coverage`), never pass silently.
- Moving shortcuts goes to quarantine, never deletion.

## Limits

- Windows has no supported API to pin, unpin, or create pin folders: pins are arranged by hand and
  only checked. The only supported route, the `ConfigureStartPins` policy, applies once and does not
  support folders ([Customize the Start layout](https://learn.microsoft.com/en-us/windows/configuration/start/layout)).
- Start menu categories use an undocumented registry interface
  (`HKCU\...\Start\TileProperties\<id>\Category`). The ID mapping comes from
  [windows-start-menu-category-editor](https://github.com/bmcleod/windows-start-menu-category-editor),
  checked against values Windows wrote itself; re-check after Windows feature updates.
- Never move a pinned shortcut: pins reference the `.lnk` path.
