# nix-dotfiles

<!-- Badges -->
<div align="center">

<!-- Core Technologies -->
![Nix](https://img.shields.io/badge/Nix-5277C3.svg?style=for-the-badge&logo=NixOS&logoColor=white)
![nix-darwin](https://img.shields.io/badge/nix--darwin-5277C3?style=for-the-badge&logo=apple&logoColor=white)
![Home Manager](https://img.shields.io/badge/Home_Manager-5277C3?style=for-the-badge&logo=home&logoColor=white)
![Determinate Systems](https://img.shields.io/badge/Determinate_Systems-5277C3?style=for-the-badge&logo=nix&logoColor=white)

<!-- Platform Support -->
![macOS](https://img.shields.io/badge/macOS_Monterey+-000000?style=for-the-badge&logo=apple&logoColor=white)
![Linux](https://img.shields.io/badge/NixOS_Ready-FCC624?style=for-the-badge&logo=linux&logoColor=black)
![Cross Platform](https://img.shields.io/badge/Cross_Platform-00D9FF?style=for-the-badge&logo=platform.sh&logoColor=white)

<!-- Security & Infrastructure -->
![SOPS Encrypted](https://img.shields.io/badge/SOPS_Encrypted-FF6B6B?style=for-the-badge&logo=keybase&logoColor=white)
![Age Encryption](https://img.shields.io/badge/Age_Keys-FF6B6B?style=for-the-badge&logo=key&logoColor=white)
![Secrets Management](https://img.shields.io/badge/Secrets_Managed-FF6B6B?style=for-the-badge&logo=vault&logoColor=white)

<!-- AI & Automation -->
![OpenCommit](https://img.shields.io/badge/OpenCommit-Integrated-4ECDC4?style=for-the-badge&logo=git&logoColor=white)

<!-- Repository Stats -->|
![License MIT](https://img.shields.io/github/license/Nickolaus/nix-dotfiles?style=for-the-badge&color=green)
![Last Commit](https://img.shields.io/github/last-commit/Nickolaus/nix-dotfiles?style=for-the-badge&color=blue)
![Contributors](https://img.shields.io/github/contributors/Nickolaus/nix-dotfiles?style=for-the-badge&color=orange)
![Repo Size](https://img.shields.io/github/repo-size/Nickolaus/nix-dotfiles?style=for-the-badge&color=purple)


<!-- Development Tools -->
![Fish Shell](https://img.shields.io/badge/Fish_Shell-00D4AA?style=for-the-badge&logo=gnu-bash&logoColor=white)
![Neovim](https://img.shields.io/badge/Neovim-57A143?style=for-the-badge&logo=neovim&logoColor=white)
![tmux](https://img.shields.io/badge/tmux-1BB91F?style=for-the-badge&logo=tmux&logoColor=white)
![WezTerm](https://img.shields.io/badge/WezTerm-4E49EE?style=for-the-badge&logo=windows-terminal&logoColor=white)

<!-- macOS Specific -->
![AeroSpace WM](https://img.shields.io/badge/AeroSpace_WM-FF69B4?style=for-the-badge&logo=apple&logoColor=white)
![Hammerspoon](https://img.shields.io/badge/Hammerspoon-FF8C00?style=for-the-badge&logo=lua&logoColor=white)
![Homebrew](https://img.shields.io/badge/Homebrew_Integrated-FBB040?style=for-the-badge&logo=homebrew&logoColor=black)


<!-- Configuration -->
![Flake Check](https://img.shields.io/badge/Flake_Check-Passing-brightgreen?style=for-the-badge&logo=checkmark&logoColor=white)

</div>

---

**A cross-platform Nix configuration for macOS (nix-darwin) and Linux (NixOS) with Home Manager integration.**

### **Key Features**: Automated Commits • Encrypted Secrets • Cross-Platform • Development Tools

## ✨ Features

- 🍎 **macOS Support**: nix-darwin with AeroSpace window manager, Homebrew integration
- 🐧 **Linux Ready**: NixOS configuration structure (example included)
- 🪟 **Windows Side**: Start menu, settings and package ownership for the Windows host of a WSL machine, with a scheduled health check ([modules/windows](modules/windows/README.md))
- 🏠 **Home Manager**: User-level configuration management
- 🔒 **Secrets Management**: SOPS-encrypted secrets with age
- 📦 **Package Management**: Organized cross-platform and platform-specific packages
- 🛠️ **Development Tools**: Go, PHP, Neovim, tmux, and more
- 🤖 **Automated Commits**: AI-generated commit messages via opencommit
- 🎨 **Modern Terminal**: WezTerm with custom configuration
- ⌨️ **Automation**: Hammerspoon-based macOS window management and shortcuts

## 📋 Requirements

### Nix Installation
You need to install Nix, but we are not using their official installer. Instead, we are using the Determinate Systems Nix Installer. You can download it [here](https://install.determinate.systems/determinate-pkg/stable/Universal)!

**Important**: Determinate Systems provides two separate operations:
- **Configuration Application**: Use `sudo darwin-rebuild switch` to apply your dotfiles changes
- **System Upgrades**: Use `sudo determinate-nixd upgrade` to upgrade the Determinate Nix system itself

To update your Determinate Nix system to the latest release:
```bash
sudo determinate-nixd upgrade
```

To apply your configuration changes:
```bash
sudo darwin-rebuild switch --flake ~/.config/nix-dotfiles --show-trace
```

### Platform-Specific Requirements

#### macOS
- **Homebrew**: Some applications require Homebrew installation
  ```bash
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  ```

#### SOPS Secrets Management (Optional)

SOPS (Secrets OPerationS) encrypts secrets using age keys for secure storage in the repository.

##### Initial Setup

1. **Install required tools**:
   ```bash
   # SOPS and age are included in the nix packages, but for initial setup you might need:
   nix-shell -p sops age
   ```

2. **Generate age key pair**:
   ```bash
   # macOS (follows Apple's Application Support directory convention)
   mkdir -p "~/Library/Application Support/sops/age"
   age-keygen -o "~/Library/Application Support/sops/age/keys.txt"
   
   # Linux (follows XDG Base Directory specification)
   mkdir -p ~/.config/sops/age
   age-keygen -o ~/.config/sops/age/keys.txt
   ```

3. **Note your public key**:
   ```bash
   # Your public key will be displayed during generation, save it!
   # It looks like: age1abc123def456...
   ```

4. **Configure .sops.yaml** (already configured in this repo):
   ```yaml
   keys:
     - &admin_key age1abc123def456...  # Your public key here
   creation_rules:
     - path_regex: secrets/.*\.yaml$
       key_groups:
         - age:
           - *admin_key
   ```

##### Managing Secrets

**Adding new secrets**:
```bash
# Create/edit encrypted file
sops home/features/secrets/example.yaml

# The file will open in your editor, add secrets in YAML format:
# api_key: "your-secret-value"
# database_password: "another-secret"
```

**Editing existing secrets**:
```bash
# Edit encrypted secrets file
sops home/features/secrets/example.yaml
```

**Viewing secrets** (for debugging):
```bash
# Decrypt and view (don't commit output!)
sops -d home/features/secrets/example.yaml
```

**Adding secrets to your configuration**:
```nix
# In any nix file where you need secrets:
sops.secrets.api_key = {
  sopsFile = ./secrets/example.yaml;
  owner = "C.Hessel";
};

# Use in configuration:
programs.some-app.apiKey = config.sops.secrets.api_key.path;
```

**SSH key management example**:
```bash
# Work repositories under ~/Programming/work use ~/.ssh/id_ed25519
mkdir -p ~/Programming/work
cd ~/Programming/work
git clone git@github.com:company/repo.git

# Personal repositories under ~/Programming/personal use ~/.ssh/id_ed25519_personal
mkdir -p ~/Programming/personal
cd ~/Programming/personal
git clone git@github.com:user/repo.git
```

##### Key Management

**Backup your private key**:
```bash
# IMPORTANT: Backup your private key securely!
# Without it, you cannot decrypt your secrets
cp ~/.config/sops/age/keys.txt ~/backup-location/
# Or on macOS:
cp "~/Library/Application Support/sops/age/keys.txt" ~/backup-location/
```

**Adding team members**:
1. Get their age public key
2. Add to `.sops.yaml` keys section
3. Re-encrypt all secrets:
   ```bash
   # Re-encrypt all secrets with new keys
   find . -name "*.yaml" -path "./home/features/secrets/*" -exec sops updatekeys {} \;
   ```

**Key Locations by Platform**:
- **macOS**: `~/Library/Application Support/sops/age/keys.txt`
- **Linux**: `~/.config/sops/age/keys.txt`

##### Troubleshooting

**Common Issues**:
- **"no key could decrypt"**: Check if your private key is in the correct location
- **"failed to decrypt"**: Ensure your public key is in `.sops.yaml` and secrets were encrypted with it
- **"age: error"**: Verify age is installed and keys.txt has correct permissions (600)

**Verify setup**:
```bash
# Check if age key exists and has correct permissions
ls -la ~/.config/sops/age/keys.txt  # Linux
ls -la "~/Library/Application Support/sops/age/keys.txt"  # macOS

# Test encryption/decryption
echo "test: secret" | sops -e /dev/stdin
```

## 🚀 Quick Start

### 1. Clone Repository
```bash
git clone <your-repo-url> ~/.config/nix-dotfiles
cd ~/.config/nix-dotfiles
```

### 2. Initial Setup

#### Using the Install Script (Recommended)
```bash
./install.sh
```

#### Manual Setup (macOS)
```bash
nix run nix-darwin -- switch --flake ~/.config/nix-dotfiles
```

#### Manual Setup (Linux)
```bash
sudo nixos-rebuild switch --flake ~/.config/nix-dotfiles/
```

#### Windows (host of a WSL machine)
```powershell
# On Windows, no checkout needed:
irm https://raw.githubusercontent.com/Nickolaus/nix-dotfiles/main/install.ps1 | iex
```
```bash
# Or from WSL, using this checkout:
./scripts/windows-apply.sh
```
Details: [modules/windows/README.md](modules/windows/README.md).

### 3. System Updates

Use the comprehensive update workflow to keep your system current:

#### Complete System Update (Recommended)
```bash
# Run the complete update workflow
./scripts/update-system.sh

# Explicitly opt into mutable Homebrew upgrades for declared packages
./scripts/update-system.sh --upgrade-brew

# Explicitly preview and prune undeclared Homebrew packages
./scripts/update-system.sh --prune-brew

# Or follow the manual steps below:
```

By default the update script keeps Homebrew activation idempotent: it renders
the nix-darwin Brewfile, updates Homebrew metadata, and installs missing
declared packages with `brew bundle --no-upgrade`. Existing Homebrew versions
are only upgraded when `--upgrade-brew` is passed, and undeclared packages are
only removed when `--prune-brew` is passed.

The same update workflow also refreshes package-manager MCP runtime pins
declared in `hosts/shared/ai-agents-lib.nix` (npm/PyPI MCP servers launched
through `npx`/`uvx`) before re-validating the configuration. Plain
`darwin-rebuild switch` / `nixos-rebuild switch` applies the pinned versions;
it does not contact registries or discover newer MCP releases.

Configuration validation checks the current platform by default. Run
`./scripts/check-config.sh --all-systems` on Linux or with a configured remote
builder when every Darwin and NixOS host must be evaluated.

#### Manual Update Workflow

**Step 1: Check System Health**
```bash
# Check Determinate Systems daemon status
sudo determinate-nixd status

# Verify current configuration is valid
nix flake check
```

**Step 2: Update Determinate Systems (if needed)**
```bash
# Upgrade Determinate Nix to latest version
sudo determinate-nixd upgrade

# Verify upgrade completed successfully
sudo determinate-nixd status
```

**Step 3: Update Configuration**
```bash
# Update flake inputs to latest versions
nix flake update

# Update npm/PyPI MCP runtime pins
./scripts/update-mcp-runtime-versions.py --write --sync-private-codex

# Validate updated configuration
nix flake check
```

**Step 4: Converge Homebrew Declarations (macOS)**
```bash
# Rendered by nix-darwin during activation; shown here for manual workflows
nix eval --raw .#darwinConfigurations.zoidberg.config.homebrew.brewfile > /tmp/nix-dotfiles-Brewfile
brew update
HOMEBREW_NO_AUTO_UPDATE=1 brew bundle --file=/tmp/nix-dotfiles-Brewfile --no-upgrade --jobs=1

# Optional mutable upgrades for declared packages only
./scripts/update-system.sh --upgrade-brew

# Optional destructive pruning after preview and confirmation
./scripts/update-system.sh --prune-brew
```

**Step 5: Apply Changes**
```bash
# macOS: Apply configuration changes
sudo darwin-rebuild switch --flake ~/.config/nix-dotfiles/ --show-trace

# Linux: Apply configuration changes  
sudo nixos-rebuild switch --flake ~/.config/nix-dotfiles/ --show-trace
```

**Step 6: Verify System Health**
```bash
# Confirm Determinate Systems is healthy
sudo determinate-nixd status

# Test new functionality
# ... test your applications and tools
```

#### Quick Updates (Configuration Only)
```bash
# When you only need to apply configuration changes:
sudo darwin-rebuild switch --flake ~/.config/nix-dotfiles/ --show-trace  # macOS
sudo nixos-rebuild switch --flake ~/.config/nix-dotfiles/ --show-trace   # Linux
```

## 🤖 AI Tools Quick Start

After installation, you have AI commit message tools with **multiple provider support**:

### OpenCommit - AI Commit Messages
```bash
# Generate AI commit messages with your preferred provider
git add .
oco                    # Generate and commit with current provider

# Preview messages without committing
oco --dry-run         # See what message would be generated

# Provider management
oco-local             # Switch to Ollama (local)
oco-cloud             # Switch to OpenAI (cloud)
oco-claude            # Switch to Claude (cloud)
oco-provider status   # Show detailed provider information

# Health checks and configuration
oco-check             # Validate setup and service status
oco-provider          # Full provider management interface
oco-profile           # Inspect or switch the local commit/general profiles

# Conventional commit types (works with any provider)
oco-feat              # Generate feat: commit
oco-fix               # Generate fix: commit
oco-docs              # Generate docs: commit
```

### Local AI - Declarative Ollama Profiles
```bash
# Service and profile status
llm-status            # Backend health, context, residency
llm-models            # Declared profiles, endpoint, install status
llm-doctor            # Reachability, cloud-disable state, profile/install checks
llm-logs              # Tail the Ollama server log

# Explicit model installation
llm-pull commit       # tavernari/git-commit-message:latest
llm-pull general      # qwen3:8b-q4_K_M
llm-pull all          # Pull all declared profiles

# Interactive and one-shot usage
llm-run general "Explain this code"
llm-run general       # Interactive shell
llm-smoke general     # Sanity-check the general profile
```

### OpenAI & Claude - Cloud Providers (Providers 2 & 3: Premium Quality)
```bash
# SOPS-Encrypted API Key Management (Automatic!)
# 1. Add your API keys to encrypted secrets:
sops home/features/secrets/secrets.yaml

# Add these keys:
# openai_api_key: sk-proj-your-openai-key
# claude_api_key: sk-ant-your-claude-key

# 2. API keys are automatically loaded when switching providers:
oco-cloud             # Auto-loads OpenAI key from encrypted secrets
oco-claude            # Auto-loads Claude key from encrypted secrets

# No manual configuration needed - everything is automated!
```

### Provider Comparison
| Provider | Speed | Quality | Cost | Privacy | Best For |
|----------|-------|---------|------|---------|----------|
| **Ollama** | ⚡ 2-3s | 🎯 Very Good | 🆓 Free | 🔒 100% Private | Daily commits, experimentation |
| **OpenAI** | ⚡ 2s | 🌟 Excellent | 💰 ~$0.01/commit | ☁️ Cloud API | Production, complex changes |
| **Claude** | ⚡ 7s | 🧠 Advanced | 💰 ~$0.02/commit | ☁️ Cloud API | Complex reasoning, refactoring |

### Model Selection by Provider
- **Ollama**: Shared declarative local profiles for commit and general tasks
- **OpenAI**: Range from cost-effective to premium models  
- **Claude**: Fast and advanced reasoning models available

### Local Profile Catalog
- **`commit`**: `tavernari/git-commit-message:latest` for fast local commit generation
- **`general`**: `qwen3:8b-q4_K_M` for lightweight local chat and explanations
- **Expected disk for declared models**: about `9.6 GB`

### Local Endpoint
- **Ollama backend**: `http://127.0.0.1:11434`
- `keep_alive=10m` means 10 minutes after the last completed request, not 10 minutes after startup.

### Agent Configuration
- Codex, Claude Code, Cursor, Vibe, OpenCode, and Pi all derive shared defaults from `aiAgents` (the client list itself is `clientTargets` in `hosts/shared/ai-agents-lib.nix`; each client has an `aiAgents.targets.<client>.enable` switch).
- Ownership is tool-specific:
  - Codex shared defaults: `/etc/codex/managed_config.toml`
  - Codex user state and trust: `~/.codex/config.toml`
  - Cursor global MCP config: `~/.cursor/mcp.json`
  - Claude Code settings: `~/.claude/settings.json`
  - Claude Code global MCPs are merged into the top-level `mcpServers` section of `~/.claude.json`
  - Vibe's `mcp_servers` array is merged (format-preserving, via `tomlkit`) into `~/.vibe/config.toml`, leaving the rest of that file (model choice, agent prefs, any manually `/mcp add`-ed servers) untouched
  - OpenCode's MCP servers are rendered into OpenCode's *system* config layer (`/etc/opencode/opencode.json` on NixOS, `/Library/Application Support/opencode/opencode.json` on macOS), the one layer a user or project config cannot override — the same ownership model as Codex's managed config. `~/.config/opencode/opencode.json` is never written by Nix (yours, and `opencode mcp add`'s). Needs OpenCode 2 (the `mcp.servers` layout); evaluation stops with a message on an older nixpkgs. Run `opencode-status`
  - Pi's `mcpServers` object is merged into `~/.pi/agent/mcp.json` (`jq`, sidecar-tracked so a server removed from `targets` is removed again), replacing exactly the Nix-managed entries; pi's own `enabled`/`exposure` toggles on them and anything you added with `pi mcp add` survive a rebuild. Run `pi-status`
- Project-specific MCPs should stay tool-native and local to the project:
  - Codex: `.codex/config.toml`
  - Cursor: `.cursor/mcp.json`
  - Claude Code: `.mcp.json`
  - Vibe: `.vibe/config.toml`
  - OpenCode: `.opencode/opencode.json`
  - Pi: `.pi/mcp.json` (loaded once the project is trusted, `/trust`)
- MCP transport schema in `aiAgents`:
  - `type = "http"` uses `url` and optional `headers`
  - `type = "sse"` uses `url` and optional `headers`
  - `type = "stdio"` uses `command`, optional `args`, and optional `env`
  - `targetOverrides.<codex|claude|cursor|vibe|opencode|pi>` customizes one logical MCP server per client (one block per `clientTargets` entry)
  - `targets = [ ]` removes a server from native per-client registration entirely (still defined, only reachable via a profile — see `aiAgents.mcpProfiles` below)
- `aiAgents.mcpProfiles` are named, on-demand compositions of `aiAgents.mcpServers`, aggregated by a FastMCP proxy (`home/features/ai/mcp-profiles.nix`) into one stdio endpoint per profile — spawned fresh per client invocation, never a persistent or shared process, so no cross-repo state leaks through a shared backend. `context7`, `fetch`, `sequential-thinking`, `time`, `github`, `headroom`, and `codebase-memory` stay natively registered for Codex/Claude/Vibe/OpenCode/Pi (cheap, and `codebase-memory` resolves its own per-repo cache at spawn time, so no cross-repo bleed even though it's global — see below). `serena`, `chrome-devtools`, `puppeteer`, `crawl4ai`, `pyghidra-mcp`, `atlassian`, `openaiDeveloperDocs`, and `memory` are `targets = [ ]` (not natively loaded everywhere); they are reachable through profiles, which add to the native servers and never repeat them — `nix-dotfiles` (`serena`), `web` (`chrome-devtools`/`puppeteer`), `web-crawl` (`crawl4ai`, after starting the local token-protected server), `reverse-engineering` (`pyghidra-mcp`, headless Ghidra binary analysis), `atlassian` (needs OAuth, so onboarding writes direct HTTP entries for Codex, Claude Code and Cursor), `openai-api` (`openaiDeveloperDocs`), and `scratchpad` (`memory`, since `@modelcontextprotocol/server-memory` defaults to one global `memory.jsonl` next to its own package, not per-repo). A repo opts in with one committed line in its own project-native MCP config, e.g. `.cursor/mcp.json: { "command": "mcp-profile-nix-dotfiles" }` (see this repo's own `.cursor/mcp.json`). Run `mcp-profile-status` for the full list and rationale. To opt a repo in **without** committing your personal profile choice (e.g. someone else's shared repo), run `mcp-profile-onboard <profile> [repo-dir]` instead: it uses Claude Code's native private `local` scope (`~/.claude.json`, zero repo footprint) where available, and for Cursor/Codex/Vibe/OpenCode/Pi writes only untracked project files kept private through `.git/info/exclude`. If that tool's project config is already tracked, onboarding refuses to mutate it; commit shared MCP config intentionally or untrack/ignore the file first.
- Ghidra tooling (`ghidra.enable`, default on where nixpkgs' `ghidra` is available) installs the suite plus `ghidra-status`, `ghidra-analyze`, and `ghidra-doctor`. It owns one job: compiled binaries with no source. Source-level structure, callers, and impact questions stay with `codebase-memory`, Graphify, and Serena. The `reverse-engineering` MCP profile adds `pyghidra-mcp`, a headless stdio bridge over the same install — no listening socket, no Ghidra GUI extension installed outside Nix. Ghidra projects are pinned to absolute paths under `~/.local/share`, so analysis never writes into a repository working tree. Headless Ghidra runs analyzers and scripts as the local user with no sandbox; isolation for untrusted samples is a separate decision.
- Crawl4AI local tooling is not installed by default. Set `crawl4ai.enable = true` in the relevant Home Manager host/user config to get the pinned `crawl4ai` helper commands (the version lives in `hosts/shared/ai-agents-lib.nix`). The `web-crawl` MCP profile expects `CRAWL4AI_API_TOKEN` and a local `crawl4ai-server` on `aiAgents.crawl4ai.serverUrl`.
- GitHub MCP is HTTP, not stdio. Every client sends the `gh` CLI's own login token: `GITHUB_MCP_TOKEN` is exported from `gh auth token` (fish init, and on Darwin the `hm-export-mcp-env` launchd agent for GUI apps), so `gh auth login` is the only setup step. Codex reads it via `bearer_token_env_var`, Vibe via `api_key_env`/`api_key_header`/`api_key_format`; Claude Code, Cursor, OpenCode and Pi have no such field, so each gets an `Authorization` header with a placeholder that the tool expands from the environment at startup — `${GITHUB_MCP_TOKEN}` (Claude Code, Pi), `${env:GITHUB_MCP_TOKEN}` (Cursor), `{env:GITHUB_MCP_TOKEN}` (OpenCode). OpenCode's placeholder is resolved by its v2 background *service* process, so after exporting the variable run `opencode service restart` from that shell (`opencode-status` lists every variable the managed config references).
- Serena is installed from a pinned upstream flake and defined through `aiAgents` for Codex, Claude Code, Cursor, and Vibe, but not natively registered by default (heaviest tool surface + slowest startup of any declared server) — reachable via the `nix-dotfiles` MCP profile (or any other profile that opts in). Use it for live symbol-aware code navigation/refactoring; keep Graphify for durable repo graphs and visualizations. Nix-language navigation needs the `nixd` binary (`home/features/packages.nix`).
- Serena's dashboard remains enabled for diagnostics, but managed MCP launches pass `--open-web-dashboard False` so agents do not open browser tabs on startup.
- Serena initialization is explicit via `serena-init-lsp` or `serena-init-jetbrains`. Project-local `.serena/` files are per-repo decisions, not globally managed dotfiles.
- `codebase-memory-mcp` is built from its pinned upstream flake and natively registered for Codex/Claude/Vibe/OpenCode/Pi, no per-repo onboarding required. Upstream's own default cache is one shared, intentionally cross-repo DB (`~/.cache/codebase-memory-mcp`) — this repo instead points `command` at `codebaseMemoryScopedWrapper` (`hosts/shared/ai-agents.nix`), a small wrapper that resolves `git rev-parse --show-toplevel` at spawn time and sets `CBM_CACHE_DIR` to a per-repo slot under `~/.cache/codebase-memory-mcp/repos/<slug>-<hash>/`, refusing to start outside a git repo rather than fall back to the shared cache. Nothing is ever written inside a repo's own working tree, so there's no tracked/untracked `.codex/config.toml` state and no rebase/branch-switch risk (`docs/codex-mcp-config-rebase-research-2026.md` covers why that matters; `docs/codebase-memory-mcp-scoped-cache-handoff.md` covers the upstream `CBM_CACHE_SCOPE=git-root` feature this wrapper stands in for). Once visible, it is the zero-token structural graph for call graphs, dead code, Cypher queries, and git-diff impact; prefer it over grep for "who calls X" / "what breaks if I change Y" questions. Graphify (below) remains the tool for deep, cross-document (code + docs + papers + media) architecture exploration invoked on demand.
- The wrapper enables `auto_index=true` on every start so new repos index transparently on first MCP connection. The global upstream cache remains separate and may be empty or have `auto_index=false`; that's expected, not a sign anything is broken. Run `codex-ai-status` from a repo to inspect active Codex MCP config, the resolved per-repo cache, and Graphify presence; run `codebase-memory-status` when you need both the global and current-repo cache details. It also contributes a short "use the graph, not broad reads" section to the shared global instructions (`agentInstructions.text` in `home/features/ai/agent-instructions.nix`), rendered once to `~/.agents/AGENTS.md` and linked as `~/.codex/AGENTS.md`, `~/.vibe/AGENTS.md` and `~/.claude/CLAUDE.md`.
- Do not run upstream `codebase-memory-mcp update` for this install: the binary is Nix-managed from the pinned `codebase-memory-mcp` flake input, so upgrades are deliberate flake pin bumps plus rebuilds. Repo graph freshness is separate and handled by scoped `auto_index`/watch or a one-off MCP `index_repository` refresh.
- `headroom` (context compression) runs as an `uvx`-resolved MCP server (`headroom_compress`/`headroom_retrieve`/`headroom_stats`, exposed via `aiAgents`) plus a declarative registry of persistent local proxies (launchd agents on macOS, systemd user services on Linux) that speak the Anthropic/OpenAI-compatible wire protocols and compress LLM traffic before forwarding it on. Every instance is one entry in `aiAgents.headroom.proxies` (single source of truth, `hosts/shared/ai-agents.nix`) — `home/features/ai/headroom.nix` itself has zero per-tool knowledge and just spins up whatever's declared there, so onboarding a future provider that needs its own upstream is one new attrset entry, never a code change. Two entries exist today: `shared` (port 8787) covers Claude Code and Codex; `vibe` (port 8788) covers Vibe's Mistral Cloud traffic, since Codex and Vibe need different upstream targets and a single proxy instance only forwards OpenAI-shaped traffic to one place. Codex and Vibe route through by default (opt-out via `headroom-pause [name]` — omit `name` to stop all instances, or give one, e.g. `headroom-pause vibe`, to stop just that tool — the same mechanism for every tool, no per-tool escape hatches) — each tool's own native base-URL override (or, for Vibe, its "mistral" provider's `api_base`, rewritten in place via a guarded `tomlkit` merge that never touches a value you've customized to something else) just points at `<entry>.url`, which forwards on to the same destination each already used (real OpenAI for Codex, real Mistral Cloud for Vibe), so nothing changes except compression. Cursor has no config file or env var for this, so it stays a one-time manual step (Settings > Models > OpenAI API Key > Advanced > Override Base URL). Run `headroom-status` for health (see `TOOLS_CHEATSHEET.md`).
- `chonkie` is installed as explicit-use local RAG ingestion and chunking tooling, not as a default codebase-analysis path. `home/features/ai/chonkie.nix` uses the same `uv tool install` pattern as Graphify for the fast-moving Python CLI, with narrow default extras (`cli`, `semantic`, `code`, `api`, `viz`) instead of `chonkie[all]`: enough for recursive/semantic/code chunking, CLI output, and local API experiments, without provider SDKs, vector DB clients, or torch. It adds `chonkie-status`, `chonkie-rag-smoke`, `chonkie-serve`, and `chonkie-update`. `chonkie-serve` binds localhost by default and refuses Headroom-reserved ports (8787/8788), but no Chonkie/Headroom tuning is applied globally; provider routing for Chonkie pipelines should be explicit per pipeline, never via global `OPENAI_BASE_URL`/`OPENAI_API_BASE`. This preserves Codex and Claude subscription auth: Chonkie local chunkers do not need subscriptions, and Chonkie provider-backed embeddings/genie features use provider API SDKs/keys rather than ChatGPT or Claude Code subscription entitlements. The upstream Chonkie agent skill is declared in the catalog as runtime-owned `external-experimental`, so it remains explicit-only by policy.
- `codeburn` is installed as a declared Darwin Homebrew formula because no nixpkgs package is available. Use it for richer local dashboards and model/task analysis (`codeburn`, `codeburn overview`, `codeburn compare`, `codeburn yield`); treat mutating features such as `codeburn optimize --apply`, `codeburn guard install`, and `codeburn menubar` as explicit review-first actions.
- `opencode` (opencode.ai) is installed from nixpkgs as a general multi-provider coding CLI and is a full `aiAgents` target: the shared MCP servers are rendered into its system config layer (see "Agent Configuration" above), `~/.config/opencode/AGENTS.md` links to the shared global instructions, rtk's own OpenCode plugin is linked at `~/.config/opencode/plugins/rtk.ts`, and catalog skills need no extra rendering because OpenCode scans `~/.agents/skills/` itself. It is *not* routed through Headroom. Run `opencode-status`; `opencode-breakglass` starts a private server without the user-level plugin layer.
- `pi` (pi.dev, nixpkgs `pi-coding-agent`) is likewise a full `aiAgents` target: shared MCP servers merged into `~/.pi/agent/mcp.json` (see above), `~/.pi/agent/AGENTS.md` linking the shared global instructions, rtk's own Pi extension linked at `~/.pi/agent/extensions/rtk.ts`, and skills read from the same `~/.agents/skills/`. Not routed through Headroom. Run `pi-status`; `pi-breakglass` starts it against a scratch agent directory that skips the managed MCP file and extensions (auth, settings and sessions carry over).
- Graphify is intentionally handled in two separate, non-conflicting layers instead of one Nix-managed integration, because those are genuinely two different use cases:
  - **Global/personal** (`home/features/ai/graphify.nix`): a plain `uv tool install "graphifyy[anthropic]"`, asserted idempotently by each switch that finds the CLI missing or changed (only installs if missing, never force-upgraded — same non-fatal, install-only-if-absent pattern as the rest of this file), puts a real `graphify` command on `PATH` in every shell on this machine regardless of project — upstream's own recommended mode for solo/ad-hoc use. `graphify-status` reports CLI presence and user-scope skill installs (`~/.claude/skills/graphify`, `~/.codex/skills/graphify`, `~/.cursor/skills/graphify`, `~/.agents/skills/graphify` — the last one is also how Vibe picks it up, via the same Agent-Skills path `caveman.nix` uses); `graphify-update` upgrades the CLI and deliberately re-runs each platform's installer to refresh those skill files (never done silently).
  - **Project-shipped** (per-repo, not Nix-managed): `graphify-onboard [dir]` scripts upstream's own recommended team-onboarding sequence — build the graph (`graphify .`), install project-scoped skill files for every onboarded platform (`graphify <platform> install --project`), wire git hooks for auto-rebuild and conflict-free `graph.json` merges (`graphify hook install`), then leave a `git status` summary of what to commit. One command instead of remembering five. Whether a repo additionally pins an exact Graphify version in its own `mise.toml` for CI reproducibility is a separate, reviewed, per-repo decision — `mise` (`programs.mise.enable`, `home/features/shell/default.nix`) and `uv` (`packages.nix`) are already present, and mise's `pipx:` backend automatically shells out to `uv tool install` whenever `uv` is on `PATH`, so that needs no dotfiles wiring either.
- Agent Graphify rule: Graphify is available lazily through the Nix-managed `graphify-auto` skill (`~/.codex/skills`, `~/.claude/skills`, `~/.agents/skills`). In git repos, agents should run `graphify-ensure` when Graphify context is requested. It creates `graphify-out/` when missing, updates it when present, and ensures project skill files/hooks. Only fall back to repo-scoped `codebase-memory` when `graphify-ensure` is unavailable or fails. For Jira/Atlassian-driven work, if the connector/curl returns only app-shell HTML, login pages, or opaque compressed output after two attempts, the agent should ask for pasted ticket text instead of inferring requirements from branch names. Codex needs Atlassian as a direct HTTP MCP server for OAuth, so the actionable setup is `mcp-profile-onboard atlassian <repo>`, then `codex mcp login atlassian`, then a new Codex session.

**🔧 For detailed AI tools usage, see [TOOLS_CHEATSHEET.md](./TOOLS_CHEATSHEET.md#-ai--llm-tools)**

## 📊 AI Model Performance

**Performance testing demonstrates provider capabilities:**

<!-- BENCHMARK_RESULTS_START -->
### 🏆 Provider Performance Overview

**Provider Performance Characteristics:**
- **Ollama (Local)**: 2-4 second response times, no API costs
- **OpenAI**: ~2 second response times, excellent quality  
- **Claude**: ~7 second response times, advanced reasoning capabilities

### 📈 Benchmarking Tools

The configuration includes comprehensive benchmarking tools for testing different models and providers:
- Use `scripts/hot-benchmark.sh` for automated performance testing
- Compare local profiles with `llm-models`, `llm-smoke`, `llm-status`, and `oco-profile status`
- Provider-specific optimization built into each configuration

**📋 For detailed analysis and recommendations, see:** `results/benchmark-results-all.md`
<!-- BENCHMARK_RESULTS_END -->

**🎯 Run your own benchmarks:**
```bash
# Test all available models
scripts/hot-benchmark.sh

# Test specific models
scripts/hot-benchmark.sh -m [model1],[model2]
```

## 🔧 Git Integration & Workflow

**⚠️ CRITICAL: Nix is Git-aware - New files MUST be added before applying configuration!**

Nix flakes ignore untracked files, so any new configuration files won't be included in your build until they're added to git. This is a safety feature but can be confusing for new users.

### Pre-Apply Git Workflow

Always follow this sequence before applying configuration changes:

```bash
# 1. Check git status first
git status

# 2. Add any new files (REQUIRED)
git add .

# 3. Validate configuration
nix flake check

# 4. Apply changes
sudo darwin-rebuild switch --flake ~/.config/nix-dotfiles --show-trace
```

### Common Git-Related Issues

- **New files ignored**: If you created new `.nix` files but they're not taking effect, check `git status` and add them
- **Partial builds**: Configuration seems incomplete or missing features → likely untracked files
- **"File not found" errors**: Nix references files that exist but aren't tracked by git

### Git Status Check

Make it a habit to check git status before every configuration change:

```bash
# Quick status check
git status --porcelain

# If you see untracked files, add them:
git add .
```

**Remember**: Nix can only see what git can see. When in doubt, check `git status` first!

## 🏗️ Architecture

This configuration is organized using a modular, cross-platform architecture:

```
├── hosts/           # System configurations per machine
├── home/            # Home Manager user configurations  
├── modules/         # System-level modules (darwin/nixos/shared)
├── lib/             # Helper functions
└── overlays/        # Package overlays
```

**📖 For detailed architecture documentation, see [ARCHITECTURE.md](./ARCHITECTURE.md)**

## ⚙️ Configuration

### Adding a New Host
1. Create `hosts/new-host/default.nix`
2. Add host configuration to `flake.nix`
3. Create user-specific file `home/new-host.nix` if needed

### Adding Features
1. Create feature module:
   - **Simple feature**: `home/features/feature-name.nix`
   - **Complex feature**: `home/features/feature-name/default.nix`
2. Add import to `home/features/default.nix`
3. Configure feature-specific settings

### Adding Packages
Packages are organized by categories with emoji headers for easy navigation:

#### Cross-Platform Packages (`home/features/packages.nix`)
Add to appropriate category:
- 📦 Development Environment & Package Managers
- 🔐 Security & Secrets Management
- 🛠️ System Utilities & CLI Tools
- ☁️ Cloud & Infrastructure Tools
- 💻 Development Languages & Runtimes
- 🔧 Development Tools & Version Control
- And more categorized sections...

#### Platform-Specific Packages
- **macOS**: Add to `home/features/darwin/packages.nix` (Communication, AI Tools, IDEs, Design, etc.)
- **Linux**: Add to `home/features/linux/packages.nix` (Browsers, Desktop Environment, Games, etc.)

### Platform-Specific Customization
- **System Level**: Add modules to `modules/darwin/` or `modules/nixos/`
- **User Level**: Add features to `home/features/darwin/` or `home/features/linux/`
- **Conditional Logic**: Use `lib.mkIf pkgs.stdenv.hostPlatform.isDarwin` for conditional activation

## 🍎 macOS-Specific Setup

### Keyboard Layout
1. Go to "System Settings > Keyboard > Text Input"
2. Click "Edit" to change layout
3. Add "German - Standard" layout for German external keyboards

Check the active input source:
```bash
defaults read com.apple.HIToolbox AppleCurrentKeyboardLayoutInputSourceID
```

### Key Remapping (Per-Keyboard Configuration)

This configuration uses **per-keyboard modifier mappings** written by Home Manager. It does not use `userKeyMapping` because that overrides per-device mappings.

#### Automatic Configuration (Home Manager)
Per-keyboard modifier mappings are applied in `home/features/darwin/keybindings/default.nix`:

- **All Keyboards (default 0-0-0)**:
  - **Command** -> **Option**
  - **Option** -> **Control**
  - **Control** -> **Command**
- **Home-office CHERRY keyboard (`046A:00DF`, macOS profile `1130-223-0`)**:
  - **Control** <-> **Command**
  - **Alt/Option** unchanged
- **Office Logitech MX Keys (`046D:B35B`, macOS profile `1133-45915-0`)**:
  - Same 3-cycle as the built-in keyboard (its raw keys are Mac-ordered)
  - **Caps Lock** explicitly remains **Caps Lock**

#### Notes
- Built-in modifier changes may require **logout/login** to take effect.
- System Settings can be used to inspect the active modifier keys, but changes should be made in Nix for persistence.
- The `zoidberg` host enables these mappings with `remapKeys = true`.
- Global `hidutil UserKeyMapping` should remain unset. If `ioreg` shows a live per-device `UserKeyMapping` for MX Keys, check Logi Options+ or reconnect the keyboard after activation.

#### Verification
Inspect the declared per-device mappings:
```bash
defaults -currentHost read -g com.apple.keyboard.modifiermapping.1130-223-0
defaults -currentHost read -g com.apple.keyboard.modifiermapping.1133-45915-0
hidutil property --get UserKeyMapping
hidutil list --matching '{"Product":"MX Keys"}'
```

### Shell Configuration
Change default shell to the Nix-managed version:
```bash
# Find your shell path (look for Nix-managed shells)
cat /etc/shells

# Change default shell
chsh -s /run/current-system/sw/bin/fish  # or your preferred shell
```

### Application Configuration
#### PhpStorm Keymap
This setup expects the **XWin Keymap** plugin to be installed in PhpStorm (JetBrains Marketplace). The keymap CSV is managed in `home/features/editors/phpstorm/winx_keymap.csv`, but the plugin still needs a one-time manual install.

### 🖥️ Monitor Management (AeroSpace)

AeroSpace places five workspaces on whichever monitors are connected and moves each workspace back to its monitor when you dock.

#### Workspaces
| Setup | Main | Built-in | LG HDR 4K |
|-------|------|----------|-----------|
| Main + built-in | 1-3 | 4-5 | – |
| Main + LG HDR 4K + built-in | 1-3 | 4 | 5 |
| Built-in only | 1-5 | – | – |

- AeroSpace binds macOS Control: the Win key on the CHERRY PC keyboard, the option key on the built-in keyboard and MX Keys (see the key table in `TOOLS_CHEATSHEET.md`).
- `Win+1`-`Win+5` switch to workspaces 1-5; add `Shift` to move the window there and follow it.
- `Win+Arrows` move focus and `Win+Shift+Arrows` move the window. The macOS Mission Control, App Exposé and Space-switching arrow shortcuts are disabled for this (`home/features/darwin/keybindings/default.nix`); Mission Control stays on `F3` and the trackpad.
- Windows on the portrait LG HDR 4K stack vertically (`default-root-container-orientation = "auto"`).

#### Configuration Files
- **AeroSpace**: `modules/darwin/aerospace/default.nix` (workspaces, shortcuts, app rules)

#### Troubleshooting
```bash
# Check if AeroSpace is running
pgrep -fl aerospace

# Show which monitor holds each workspace
aerospace list-workspaces --all --format '%{workspace} %{monitor-name}'
```

### 🖱️ Mouse Gesture Automation (Logitech MX Master 3S)

Configure your MX Master 3S gesture button to trigger workspace and window management using existing keyboard shortcuts.

#### ✅ Recommended Setup

**In Logitech Options+:**
1. **Open Logitech Options+** and select your MX Master 3S
2. **Go to "Buttons" or "Gestures" tab**
3. **Configure the Gesture Button (thumb button):**

| **Gesture** | **Action** | **Keystroke** | **Function** |
|-------------|------------|---------------|--------------|
| **← Left**  | Send Keys  | `Ctrl+Shift+P` | Previous workspace |
| **→ Right** | Send Keys  | `Ctrl+Shift+N` | Next workspace |
| **↑ Up**    | Send Keys  | `Cmd+Ctrl+F` | **Toggle Fullscreen** |
| **↓ Down**  | Send Keys  | `Ctrl+Shift+S` | **Shottr area capture** |
| **Click Only** | Mission Control | – | **Mission Control** (window overview) |

#### 🎯 Why This Setup Works Great

**Perfect for any display orientation:**
- **Left/Right**: Workspace navigation (direction-independent)
- **Up**: Fullscreen toggle - works in all macOS apps, intuitive (up = bigger)
- **Down**: Screenshot selection - incredibly useful for documentation/sharing
- **Click**: Mission Control - quick window overview without accidental screenshots

**No spatial confusion** with rotated displays - these are app-level and system-level actions.

#### 🔄 Alternative Options (If You Prefer Different Actions)

**Screenshot Alternatives:**
- **Down**: `Ctrl+Shift+F` → Full screen Shottr capture
- **Down**: `Ctrl+Shift+W` → Window Shottr capture

macOS's own `Cmd+Shift+3/4/5` screenshots are disabled: those keys are physical Ctrl+Shift+3..5, which switch terminal tabs.

#### Screenshot Shortcuts

**macOS (Shottr via Hammerspoon):**
- `Ctrl+Shift+S`: area capture (physical Win+Shift+S, as on Windows)
- `Ctrl+Shift+T`: OCR (physical Win+Shift+T)
- `Ctrl+Shift+W`: window capture (physical Win+Shift+W)
- `Ctrl+Shift+F`: fullscreen capture (physical Win+Shift+F)
- Scrolling and repeat capture: Shottr's menu
- Turn off Shottr's own hotkeys in Shottr → Settings → Hotkeys, so no capture fires twice

These are logical macOS shortcuts as seen by Hammerspoon after the keyboard modifier mappings in `home/features/darwin/keybindings/default.nix` have been applied. Logitech Options+ should send the shortcut shown in macOS, for example `Ctrl+Shift+S` for the mouse down gesture, even if the physical keyboard has Control and Command remapped.

Configuration lives in:
- `home/features/darwin/keybindings/hammerspoon/config/ScreenshotShortcuts.lua`: Shottr URL bindings
- `home/features/darwin/keybindings/hammerspoon/config/init.lua`: loads the screenshot shortcut module
- `home/features/darwin/keybindings/hammerspoon/default.nix`: links `~/.hammerspoon` and reloads Hammerspoon when the config source changes

The Hammerspoon activation hook reloads through `hs.ipc` when available. If IPC is unavailable, it restarts Hammerspoon and only records the reload marker after IPC responds again. This prevents a failed reload from being treated as successfully applied.

Useful checks:
```bash
# Confirm the generated Hammerspoon files are linked
ls -la ~/.hammerspoon/init.lua ~/.hammerspoon/ScreenshotShortcuts.lua

# Confirm Hammerspoon IPC is available
hs -c 'return "hammerspoon-ok"'

# List active Shottr hotkeys
hs -c 'for _, h in ipairs(hs.hotkey.getHotkeys()) do if h.msg and string.match(h.msg, "Shottr") then print(h.idx .. " " .. h.msg) end end'
```

**Linux (Hyprland):**
- `Print`: area capture to clipboard
- `Super+Shift+S`: area capture to clipboard (same key as macOS and Windows)
- `Shift+Print`: area capture to Swappy for annotation
- `Super+Print`: area capture saved to `~/Pictures`

**Window Management Alternatives:**
- **Up**: `Ctrl+Shift+Space` → Toggle floating/tiling layout (AeroSpace)
- **Down**: `Cmd+H` → Hide current app (more reversible than minimize)

**Click-Only Alternatives:**
- **Click**: `Alt+Tab` → App switcher
- **Click**: `F3` → Mission Control (alternative shortcut)

#### 🚫 What NOT to Configure

**Avoid conflicts by keeping Options+ simple:**
- Don't use gesture button for "Default" mouse actions
- Don't enable "Smart Actions" that might interfere
- Use Options+ **only** for DPI, polling rate, and battery settings
- Keep gesture detection **only** for the thumb button

#### ✅ Why This Works

1. **Display-agnostic**: No directional confusion with rotated/portrait monitors
2. **Universal shortcuts**: `Cmd+Ctrl+F` and the Mission Control action work system-wide in all apps
3. **Intuitive mapping**: Up = bigger (fullscreen), Down = screenshot, Click = overview (Mission Control)
4. **Reliable**: Uses standard HID keyboard events
5. **Integrated**: Leverages existing Aerospace workspace shortcuts  
6. **Conflict-free**: No event interception issues
7. **Persistent**: Survives system updates and reboots

## 🧪 Testing

### Validate Configuration
```bash
nix flake check
```

### Test Build (Dry Run)
```bash
# macOS
nix build .#darwinConfigurations.zoidberg.system --dry-run

# Linux  
nix build .#nixosConfigurations.farnsworth.config.system.build.toplevel --dry-run
```

## 🔧 Troubleshooting

### 🛡️ Safety First: Nix Cannot Break Your System

**Nix is designed to be extremely safe** - you cannot break your macOS system with these configurations:

#### ✅ What CANNOT Be Broken:
- **Core macOS system** - Nix doesn't touch `/System/`, `/usr/`, etc.
- **Boot process** - Your Mac will always boot normally
- **Existing applications** - Non-Nix apps remain untouched
- **User data** - Documents, photos, etc. are completely safe
- **System recovery** - macOS recovery mode always works

### 🔄 Rollback Mechanisms

If anything doesn't work as expected, you have multiple safety nets:

#### System (nix-darwin) Rollback
```bash
# List available system generations
sudo nix-env --list-generations --profile /nix/var/nix/profiles/system

# Rollback to previous generation
sudo nix-env --rollback --profile /nix/var/nix/profiles/system

# Switch to specific generation (replace 42 with desired number)
sudo nix-env --switch-generation 42 --profile /nix/var/nix/profiles/system
```

#### Home Manager Rollback
```bash
# List Home Manager generations
home-manager generations

# Rollback to previous generation (copy the path from generations output)
/nix/store/[hash]-home-manager-generation/activate
```

#### Emergency Fallback
```bash
# Use original shell if new shell doesn't work
/bin/bash

# Check system status
launchctl list | grep nix-daemon
```

### 🔍 Common Issues & Solutions

| **Issue** | **Symptoms** | **Solution** |
|-----------|--------------|--------------|
| **Build Failures** | `nix flake check` fails | Run with `--show-trace` for details |
| **Shell Issues** | Terminal doesn't start properly | Use `/bin/bash`, then rollback |
| **Missing Secrets** | SOPS decryption errors | Check age key location and permissions |
| **Platform Detection** | Wrong packages installed | Verify `pkgs.stdenv.hostPlatform.isDarwin` logic |
| **Determinate Daemon Issues** | Service not responding | Check with `sudo determinate-nixd status` |
| **Permission Errors** | `/nix/store` access denied | Restart daemon: `sudo launchctl kickstart -k system/org.nixos.nix-daemon` |
| **Generation Not Found** | Rollback fails | List generations first, use valid number |

### 🚨 Step-by-Step Recovery

#### 1. Configuration Won't Build
```bash
# Check for syntax errors
nix flake check --show-trace

# Try building without applying
nix build .#darwinConfigurations.zoidberg.system --show-trace

# If successful, apply normally
sudo darwin-rebuild switch --flake . --show-trace
```

#### 2. System Feels Broken After Apply
```bash
# Check current generation
sudo nix-env --list-generations --profile /nix/var/nix/profiles/system

# Rollback to previous (second-to-last) generation
sudo nix-env --rollback --profile /nix/var/nix/profiles/system

# Reboot if necessary (usually not required)
sudo reboot
```

#### 3. Terminal/Shell Issues
```bash
# Use safe shell
/bin/bash

# Check what shell is set
echo $SHELL

# Reset to bash temporarily
chsh -s /bin/bash

# After fixing config, switch back
chsh -s /run/current-system/sw/bin/fish
```

#### 4. Home Manager Issues
```bash
# Check Home Manager status
home-manager generations

# Rollback Home Manager only
/nix/store/[previous-generation-hash]/activate

# Or rebuild Home Manager separately
home-manager switch --flake .
```

### 🔧 Determinate Systems Troubleshooting

#### Daemon Management
```bash
# Check daemon status and configuration
sudo determinate-nixd status

# Check current version
determinate-nixd version

# Upgrade to latest version
sudo determinate-nixd upgrade

# Restart daemon if needed
sudo launchctl kickstart -k system/org.nixos.nix-daemon
```

#### Configuration Issues
```bash
# Check Determinate Systems configuration
cat /etc/nix/nix.conf                    # Managed by Determinate (read-only)
cat /etc/nix/nix.custom.conf             # Your custom settings (if any)

# View your dotfiles Determinate config
cat hosts/shared/determinate-darwin.nix    # macOS (zoidberg): the Determinate-owned nix.custom.conf
cat hosts/shared/nix-settings-nixos.nix   # NixOS hosts: nix.settings and nix.gc

# Test configuration validity
nix eval .#darwinConfigurations.zoidberg.system.config.system.stateVersion
```

#### Service Diagnostics
```bash
# Check if daemon is running
launchctl list | grep nix-daemon

# Check nix store integrity
nix store verify --all

# View daemon logs (if available)
sudo launchctl print system/org.nixos.nix-daemon
```

### 🆘 Recovery Options

#### Safe Recovery (Recommended)
```bash
# 1. Rollback system generation
sudo nix-env --rollback --profile /nix/var/nix/profiles/system

# 2. If daemon issues, restart Determinate service
sudo launchctl kickstart -k system/org.nixos.nix-daemon

# 3. Check daemon status
sudo determinate-nixd status
```

#### Advanced Recovery (If needed)
```bash
# Reset Determinate authentication (if auth issues)
sudo determinate-nixd auth reset

# Reinstall Determinate Nix (preserves configurations)
# Download latest from: https://install.determinate.systems/determinate-pkg/stable/Universal
# Or use command line:
curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install
```

### 📊 Health Check Commands

```bash
# Complete system health check
echo "=== Determinate Systems Status ===" && \
sudo determinate-nixd status && \
echo -e "\n=== Nix Store Health ===" && \
nix store verify --all && \
echo -e "\n=== Configuration Validity ===" && \
nix flake check --show-trace && \
echo -e "\n=== Current Generation ===" && \
sudo nix-env --list-generations --profile /nix/var/nix/profiles/system | tail -3
```

### 📞 Getting Help

- **Configuration Errors**: Use `--show-trace` for detailed error messages
- **Architecture Questions**: Review [ARCHITECTURE.md](./ARCHITECTURE.md)
- **Determinate Issues**: Check daemon status with `sudo determinate-nixd status`
- **Platform Problems**: Verify platform detection logic with `uname -a`

**Remember**: 
- **Determinate Systems manages** `/etc/nix/nix.conf` - never modify it manually
- **Use** `/etc/nix/nix.custom.conf` for custom Nix configuration
- **Your dotfiles config** is in `hosts/shared/determinate-darwin.nix` (macOS) or `hosts/shared/nix-settings-nixos.nix` (NixOS)
- **Nix is designed for safe experimentation** - you can always roll back!

## 📚 Resources

- [Nix Manual](https://nixos.org/manual/nix/stable/)
- [Home Manager Options](https://nix-community.github.io/home-manager/options.html)
- [nix-darwin Options](https://daiderd.com/nix-darwin/manual/index.html)
- [NixOS Options](https://search.nixos.org/options)
