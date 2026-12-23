#!/usr/bin/env bash
# Apply the Windows side of this checkout from inside WSL: runs install.ps1 on the Windows host
# through WSL interop, using the working tree (uncommitted and untracked files included).
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: scripts/windows-apply.sh [options]

Install or update the Windows side (modules/windows + hosts/<host>/windows) on the Windows
host this WSL distro runs on, register its scheduled health check, and apply the declared state.

Options:
  --check           Only run the health check from this working tree (no install, no system
                    changes; writes reports\check.json in the state folder)
  --host NAME       Host config to use (default: the Windows computer name, lowercased)
  --no-task         Do not register the scheduled task
  --no-apply        Install only; do not run the health check with -Fix
  --allow-defaults  Converge even if the host has no config (module defaults only)
  --uninstall       Remove the installed files and the scheduled task (state is kept)
  -h, --help        Show this help
EOF
}

check=false
host_args=()
install_args=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --check) check=true; shift ;;
        --host)
            [[ $# -ge 2 ]] || { echo "error: --host needs a value" >&2; usage >&2; exit 2; }
            host_args=(-HostName "$2")
            shift 2
            ;;
        --no-task) install_args+=(-NoTask); shift ;;
        --no-apply) install_args+=(-NoApply); shift ;;
        --allow-defaults) install_args+=(-AllowDefaults); shift ;;
        --uninstall) install_args+=(-Uninstall); shift ;;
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

if [[ "$check" == true ]]; then
    if [[ ${#install_args[@]} -gt 0 ]]; then
        echo "error: --check cannot be combined with install options" >&2
        exit 2
    fi
    exec powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass \
        -File "$(wslpath -w "$REPO_ROOT/modules/windows/Test-WindowsHealth.ps1")" \
        -ReportName check \
        "${host_args[@]}"
fi

rev=$(git rev-parse --short HEAD)
if [[ -n "$(git status --porcelain)" ]]; then
    rev="$rev-dirty"
fi

exec powershell.exe -NoProfile -ExecutionPolicy Bypass \
    -File "$(wslpath -w "$REPO_ROOT/install.ps1")" \
    -Source "$(wslpath -w "$REPO_ROOT")" \
    -Rev "$rev" \
    "${host_args[@]}" \
    "${install_args[@]}"
