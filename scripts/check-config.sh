#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

all_systems=false
skip_skill_scan=false

check_candidate_skills() {
    if [[ "$skip_skill_scan" == true ]]; then
        if [[ -n "${CI:-}" ]]; then
            echo "error: SkillSpector bypass is forbidden in CI" >&2
            return 2
        fi
        echo "Skipping SkillSpector gate (explicit emergency bypass)." >&2
        return 0
    fi

    local manifest=$1
    local scan_rc=0
    ./scripts/check-skills.sh --manifest "$manifest" || scan_rc=$?
    if [[ "$scan_rc" -ne 0 ]]; then
        echo "SkillSpector gate failed" >&2
        return "$scan_rc"
    fi
}

check_candidate_skills_from_flake() {
    local config_attr=$1
    local manifest
    local eval_rc=0
    manifest=$(mktemp "${TMPDIR:-/tmp}/nix-dotfiles-catalog.XXXXXX")
    if ! nix eval --raw "$config_attr" > "$manifest"; then
        rm -f -- "$manifest"
        echo "error: could not evaluate candidate catalog manifest" >&2
        return 1
    fi
    check_candidate_skills "$manifest" || eval_rc=$?
    rm -f -- "$manifest"
    return "$eval_rc"
}

secrets_file="home/features/secrets/secrets.yaml"

# Every sops-nix secret resolves a top-level key out of secrets.yaml at
# activation time, so a name that exists in Nix but not in the encrypted file
# only fails once the secrets are installed. Compare the two statically, which
# needs no age identity and therefore also runs on machines that cannot decrypt.
check_sops_secrets() {
    local config_attr=$1
    local declared yaml_keys missing

    echo "Checking SOPS secret declarations..."
    if ! declared=$(nix eval --raw "$config_attr" --apply \
        'x: builtins.concatStringsSep "\n" (map (s: s.key) (builtins.attrValues x))'); then
        echo "error: could not evaluate sops.secrets" >&2
        return 1
    fi

    yaml_keys=$(grep -E '^[A-Za-z0-9_]+:' "$secrets_file" | sed 's/:.*//' || true)

    missing=$(comm -23 <(sort <<< "$declared") <(sort <<< "$yaml_keys"))
    if [[ -n "$missing" ]]; then
        echo "error: declared in Nix but absent from $secrets_file:" >&2
        echo "$missing" >&2
        return 1
    fi
}

usage() {
    cat << 'EOF'
Usage: ./scripts/check-config.sh [--all-systems]

Validate the current platform by default. Use --all-systems from a Linux
machine or a configured remote builder to evaluate every declared host.
The SkillSpector gate is enabled by default; only update-system.sh may bypass
it after interactive confirmation with --skip-skill-scan.
EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --all-systems)
                all_systems=true
                ;;
            --skip-skill-scan)
                skip_skill_scan=true
                ;;
            --help | -h)
                usage
                exit 0
                ;;
            *)
                echo "Unknown option: $1" >&2
                usage >&2
                exit 1
                ;;
        esac
        shift
    done
}

check_darwin() {
    echo "Checking AI agent catalog candidate..."
    nix eval '.#darwinConfigurations.zoidberg.config.home-manager.users."C.Hessel".home.file.".agents/catalog/manifest.json".text' > /dev/null
    echo "Realizing SkillSpector scan sources..."
    nix build --no-link '.#darwinConfigurations.zoidberg.config.home-manager.users."C.Hessel".aiAgentCatalog.scanSourcesClosure'
    check_candidate_skills_from_flake '.#darwinConfigurations.zoidberg.config.home-manager.users."C.Hessel".home.file.".agents/catalog/manifest.json".text'
    if command -v agent-catalog-check > /dev/null 2>&1 && [ -f "$HOME/.agents/catalog/manifest.json" ]; then
        echo "Checking applied AI agent catalog..."
        agent-catalog-check
    else
        echo "Skipping applied AI agent catalog check (agent-catalog-check or manifest not present yet)."
    fi

    check_sops_secrets '.#darwinConfigurations.zoidberg.config.home-manager.users."C.Hessel".sops.secrets'

    echo "Evaluating Darwin host: zoidberg"
    nix eval .#darwinConfigurations.zoidberg.config.system.build.toplevel.drvPath > /dev/null
}

check_nixos() {
    local host=$1
    local system=$2

    echo "Evaluating NixOS host: $host"
    nix eval ".#nixosConfigurations.$host.config.system.build.toplevel.drvPath" > /dev/null
    echo "Realizing SkillSpector scan sources..."
    nix build --no-link ".#nixosConfigurations.$host.config.home-manager.users.\"C.Hessel\".aiAgentCatalog.scanSourcesClosure"
    check_candidate_skills_from_flake ".#nixosConfigurations.$host.config.home-manager.users.\"C.Hessel\".home.file.\".agents/catalog/manifest.json\".text"
    check_sops_secrets ".#nixosConfigurations.$host.config.home-manager.users.\"C.Hessel\".sops.secrets"

    echo "Evaluating installer package: farnsworth-installer $system"
    nix eval ".#packages.$system.farnsworth-installer.drvPath" > /dev/null
}

check_wsl() {
    local host=$1

    echo "Evaluating NixOS host: $host"
    nix eval ".#nixosConfigurations.$host.config.system.build.toplevel.drvPath" > /dev/null
    echo "Realizing SkillSpector scan sources..."
    nix build --no-link ".#nixosConfigurations.$host.config.home-manager.users.\"C.Hessel\".aiAgentCatalog.scanSourcesClosure"
    check_candidate_skills_from_flake ".#nixosConfigurations.$host.config.home-manager.users.\"C.Hessel\".home.file.\".agents/catalog/manifest.json\".text"
    check_sops_secrets ".#nixosConfigurations.$host.config.home-manager.users.\"C.Hessel\".sops.secrets"
    check_windows_ai_bundle "$host"
}

# Builds a WSL host's native Windows AI bundle and its scan (home/features/ai/windows-bundle.nix): no
# store or /run/ paths, no credential-shaped strings, no Linux-only commands, no symlinks.
check_windows_ai_bundle() {
    local host=$1
    local enabled system

    # Assigned first: inside the condition a failed evaluation would look like "off".
    enabled=$(nix eval ".#nixosConfigurations.$host.config.aiAgents.windows.enable") || return 1
    if [[ "$enabled" != true ]]; then
        echo "Skipping Windows AI bundle for $host (aiAgents.windows.enable is off)."
        return 0
    fi
    system=$(nix eval --raw ".#nixosConfigurations.$host.pkgs.stdenv.hostPlatform.system")
    echo "Building and scanning the Windows AI bundle: $host"
    nix build --no-link ".#checks.$system.windows-ai-bundle-$host"
}

check_home_configs() {
    local name=$1

    echo "Evaluating standalone Home Manager: $name"
    nix eval ".#homeConfigurations.\"$name\".activationPackage.drvPath" > /dev/null
    check_sops_secrets ".#homeConfigurations.\"$name\".config.sops.secrets"
}

check_all_systems() {
    echo "Checking all flake systems..."
    nix flake check --all-systems
    check_darwin
    check_nixos farnsworth aarch64-linux
    check_nixos farnsworth-x86 x86_64-linux
    check_wsl bender
    check_wsl bender-aarch64
    check_home_configs "C.Hessel"
    check_home_configs "C.Hessel-aarch64"
}

check_native_system() {
    echo "Checking current-system flake outputs..."
    nix flake check

    case "$(uname -s):$(uname -m)" in
        Darwin:*)
            check_darwin
            ;;
        Linux:aarch64)
            if grep -qi microsoft /proc/version 2>/dev/null; then
                check_wsl bender-aarch64
            else
                check_nixos farnsworth aarch64-linux
            fi
            ;;
        Linux:x86_64)
            if grep -qi microsoft /proc/version 2>/dev/null; then
                check_wsl bender
            else
                check_nixos farnsworth-x86 x86_64-linux
            fi
            ;;
        *)
            echo "Unsupported platform: $(uname -s) $(uname -m)" >&2
            exit 1
            ;;
    esac
}

parse_args "$@"

if [[ "$all_systems" == true ]]; then
    check_all_systems
else
    check_native_system
fi

echo "Configuration checks passed."
