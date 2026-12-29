#!/usr/bin/env bash
# Re-lock the Python dependencies of the MCP profile gateway
# (home/features/ai/mcp-profile-gateway.py.lock) for the fastmcp version pinned in
# hosts/shared/ai-agents-lib.nix. Extra arguments go to `uv lock`, e.g. --upgrade.

set -euo pipefail

cd "$(dirname "$0")/.."

version="$(sed -n '/depName=fastmcp /{n;s/^ *fastmcp = "\([^"]*\)";$/\1/p;}' hosts/shared/ai-agents-lib.nix)"
if [[ -z "$version" ]]; then
    echo "error: no fastmcp pin found in hosts/shared/ai-agents-lib.nix" >&2
    exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

script="$work/mcp-profile-gateway.py"
sed "s/@fastmcpVersion@/$version/" home/features/ai/mcp-profile-gateway.py > "$script"
cp home/features/ai/mcp-profile-gateway.py.lock "$script.lock" 2>/dev/null || true
uv lock --script "$script" "$@"
cp "$script.lock" home/features/ai/mcp-profile-gateway.py.lock
echo "locked fastmcp $version: home/features/ai/mcp-profile-gateway.py.lock"
