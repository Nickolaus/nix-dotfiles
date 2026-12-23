#!/usr/bin/env bash
# Apply the Windows side of this checkout from inside WSL: runs install.ps1 on the Windows host
# through WSL interop, using the working tree (uncommitted and untracked files included).
set -euo pipefail

usage() {
    cat <<'USAGE'
Usage: scripts/windows-apply.sh [options]

Install or update the Windows side (modules/windows + hosts/<host>/windows) on the Windows
host this WSL distro runs on, register its scheduled health check, and apply the declared state.
When the flake has windows-ai-bundle-<host> (aiAgents.windows.enable), it is built here and
installed too (Claude Code and Codex files in the Windows profile).

On a host with windowsSetup.applyOnSwitch (bender), `nixos-rebuild switch` updates an existing
install by itself; this script is still needed for the first install, the first AI deployment,
untracked files, and to retry without a new commit.

Options:
  --check           Only run the health check from this working tree (no install, no system
                    changes; writes reports\check.json in the state folder)
  --host NAME       Host config to use (default: the Windows computer name, lowercased)
  --no-ai           Do not build or install the AI bundle (the installed one stays)
  --no-task         Do not register the scheduled task
  --no-apply        Install only; do not run the health check with -Fix
  --allow-defaults  Converge even if the host has no config (module defaults only)
  --uninstall       Remove the installed files and the scheduled task; deployed AI files go
                    to quarantine (state is kept)
  -h, --help        Show this help
USAGE
}

check=false
ai=true
uninstall=false
host=""
install_args=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --check) check=true; shift ;;
        --host)
            [[ $# -ge 2 ]] || { echo "error: --host needs a value" >&2; usage >&2; exit 2; }
            host="$2"
            shift 2
            ;;
        --no-ai) ai=false; shift ;;
        --no-task) install_args+=(-NoTask); shift ;;
        --no-apply) install_args+=(-NoApply); shift ;;
        --allow-defaults) install_args+=(-AllowDefaults); shift ;;
        --uninstall) install_args+=(-Uninstall); uninstall=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "error: unknown argument: $1" >&2; usage >&2; exit 2 ;;
    esac
done

REPO_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$REPO_ROOT"

if ! command -v wslpath >/dev/null 2>&1 || ! command -v powershell.exe >/dev/null 2>&1; then
    echo "error: needs WSL with Windows interop (wslpath and powershell.exe on PATH)" >&2
    exit 1
fi

# A WSL session started from PowerShell 7 hands PowerShell 7's PSModulePath to every interop call,
# and Windows PowerShell 5.1 then has no Get-FileHash (observed). An empty PSModulePath shared
# through WSLENV makes 5.1 use its own default path, as the switch-time run does
# (home/features/windows/apply-on-switch.nix; WSLENV:
# https://learn.microsoft.com/en-us/windows/wsl/filesystems#share-environment-variables-between-windows-and-wsl-with-wslenv).
export PSModulePath=
export WSLENV="PSModulePath${WSLENV:+:$WSLENV}"

if [[ "$check" == true && ${#install_args[@]} -gt 0 ]]; then
    echo "error: --check cannot be combined with install options" >&2
    exit 2
fi

# install.ps1 defaults to the computer name too; resolving it here picks the matching bundle.
if [[ -z "$host" ]]; then
    # shellcheck disable=SC2016 # PowerShell expands it, not bash
    host=$(powershell.exe -NoProfile -NonInteractive -Command '$env:COMPUTERNAME' | tr -d '\r' | tr '[:upper:]' '[:lower:]')
fi
if [[ ! "$host" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
    echo "error: invalid host name: '$host'" >&2
    exit 2
fi

ai_args=()
if [[ "$ai" == true && "$uninstall" == false ]]; then
    system=$(nix eval --raw --impure --expr 'builtins.currentSystem')
    # Assigned first: inside the condition a failed evaluation would look like "no bundle".
    packages=$(nix eval --json ".#packages.$system" --apply builtins.attrNames)
    if grep -qF "\"windows-ai-bundle-$host\"" <<<"$packages"; then
        echo "==> Building .#windows-ai-bundle-$host" >&2
        bundle=$(nix build --no-link --print-out-paths ".#windows-ai-bundle-$host")
        ai_args=(-AiBundle "$(wslpath -w "$bundle")")
    else
        echo "==> No windows-ai-bundle-$host in this flake (aiAgents.windows.enable is off): AI bundle unchanged" >&2
    fi
fi

if [[ "$check" == true ]]; then
    exec powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass \
        -File "$(wslpath -w "$REPO_ROOT/modules/windows/Test-WindowsHealth.ps1")" \
        -ReportName check \
        -HostName "$host" \
        "${ai_args[@]}"
fi

# This replaces what the last switch installed, so the switch must not take its own marker for the
# state of Windows (home/lib/windows-apply-step.nix): the next new generation runs again.
rm -f -- "$HOME/.cache/nix-dotfiles/activation/windows-apply"

rev=$(git rev-parse --short HEAD)
if [[ -n "$(git status --porcelain)" ]]; then
    rev="$rev-dirty"
fi

exec powershell.exe -NoProfile -ExecutionPolicy Bypass \
    -File "$(wslpath -w "$REPO_ROOT/install.ps1")" \
    -Source "$(wslpath -w "$REPO_ROOT")" \
    -Rev "$rev" \
    -HostName "$host" \
    "${ai_args[@]}" \
    "${install_args[@]}"
