# 🛠️ Development Tools Cheatsheet

A comprehensive reference for all the enhanced tools in your nix-dotfiles configuration.

## 📋 Table of Contents

- [🖥️ Monitor Management](#️-monitor-management)
- [🔧 Git Workflow](#-git-workflow)
- [🤖 AI & LLM Tools](#-ai--llm-tools)
- [🖥️ Enhanced Tmux](#️-enhanced-tmux)
- [⚡ Workflow Automation](#-workflow-automation)
- [📊 System Monitoring](#-system-monitoring)
- [🌐 Network Tools](#-network-tools)
- [💻 Development Environment](#-development-environment)
- [🧪 Code Quality & Testing](#-code-quality--testing)
- [📝 Documentation & Viewing](#-documentation--viewing)
- [🚀 Productivity Utilities](#-productivity-utilities)

---

## 🖥️ Monitor Management

### AeroSpace Workspaces

**AeroSpace places five workspaces on the connected monitors and moves each workspace back to its monitor when you dock.**

#### Workspace Placement
```bash
# Main + built-in:               1-3 main, 4-5 built-in
# Main + LG HDR 4K + built-in:   1-3 main, 4 built-in, 5 LG HDR 4K
# Built-in only:                 1-5 built-in
# Windows on the portrait LG HDR 4K stack vertically.
```

#### Keyboard Shortcuts
Keys are named by their position on a PC keyboard, which the modifier remap
(`home/features/darwin/keybindings/default.nix`) makes the same on every keyboard:

| Key | macOS sees | CHERRY PC keyboard | Built-in / MX Keys |
|-----|------------|--------------------|--------------------|
| Ctrl | Command | Ctrl | control key |
| Win | Control | Win | option key |
| Alt | Option | Alt | command key |

AeroSpace binds macOS Control, i.e. **Win**:
```bash
Win + 1..5               # Switch to workspace 1-5
Win + Shift + 1..5       # Move window to workspace 1-5 and follow
Win + Arrows             # Focus window (macOS Mission Control/Spaces arrow shortcuts are disabled)
Win + Shift + Arrows     # Move window
Win + Shift + P / N      # Previous / next workspace
Win + Alt + Left/Right   # Focus monitor
Win + T                  # Toggle tiles horizontal/vertical
Alt + F4                 # Close focused window
Alt + Tab                # Window switcher (AltTab app)
Ctrl + Tab               # Next tab in the app (Hammerspoon TabSwitch.lua; macOS Cmd+Tab switcher disabled)
```

#### Terminal keys
In WezTerm and Ghostty the physical Ctrl key is the shell's Ctrl, as in Windows
Terminal; tab keys follow WezTerm's Linux defaults, so WezTerm on the Linux hosts
behaves the same. One source: `home/features/terminals/terminal-keys.nix`.

```bash
Ctrl + C                 # Copy (and clear the selection) when text is selected, else interrupt (^C)
Ctrl + V                 # Paste
Ctrl + R / L / D / A / W # Shell keys (history, clear, EOF, line start, delete word)
Ctrl + Shift + C / V     # Copy / paste
Ctrl + Shift + T / N / W # New tab / new window / close tab
Ctrl + Shift + 1..9      # Go to tab 1..9
Ctrl + Tab / PageDown    # Next tab (Shift+Tab / PageUp: previous)
Ctrl + Shift + F / P / K # Find / command palette / clear scrollback
Ctrl + + / - / 0         # Font size up / down / reset
Ctrl + Alt + Left/Right  # Line start / end
Ctrl + Backspace/Delete  # Delete word backward / forward
Alt + key                # Meta (left Alt, so Alt+Left/Right is the shell's, as on Linux)
AltGr + key              # Characters @ { [ ] } \ ~ |
```

The integrated terminal of VS Code-based editors (VS Code, Grok Build/Cursor) gets
Ctrl+C/V, Ctrl+Shift+C/V, Ctrl+A/D/E/L/R/U/W/Y/Z, Ctrl+Left/Right, Ctrl+Alt+Left/Right
and Ctrl+Backspace/Delete; tabs, Ctrl+H and the Ctrl+K chords stay the editor's.
All of them share one managed `keybindings.json` from `home/features/editors/vscode-family/`;
add another editor to its `editors` list. PhpStorm's terminal has no key-sequence
setting: there the Win key is the shell's Ctrl.

#### Monitoring & Debugging
```bash
# Check AeroSpace status
pgrep -fl aerospace

# View current workspace
aerospace list-workspaces --focused

# Show which monitor holds each workspace
aerospace list-workspaces --all --format '%{workspace} %{monitor-name}'

# List windows in workspace
aerospace list-windows --workspace 5
```

#### Configuration Files
- **AeroSpace Config**: `modules/darwin/aerospace/default.nix`

#### Troubleshooting
```bash
# Restart AeroSpace service
launchctl kickstart -k gui/$(id -u)/org.nixos.aerospace

# Restart Hammerspoon
# Hammerspoon → Reload Config
```

---

## 🔧 Git Workflow

### Lazygit - Terminal Git UI
```bash
# Start lazygit in current repo
lazygit

# Key bindings inside lazygit:
# j/k          - Navigate up/down
# h/l          - Navigate left/right between panels
# space        - Stage/unstage files
# c            - Commit
# P            - Push
# p            - Pull
# enter        - View diff/details
# q            - Quit
# ?            - Help
```

### Delta - Enhanced Git Diff (Already configured!)
```bash
# Your git is already configured to use delta automatically
git diff              # Shows beautiful syntax-highlighted diffs
git log -p            # Shows commit history with enhanced diffs
git show HEAD         # Shows last commit with delta formatting
```

---

## 🤖 AI & LLM Tools

### OpenCommit - AI-Powered Commit Messages (Tri-Provider System)

**Generate intelligent commit messages using your choice of three AI providers: local Ollama, cloud OpenAI, or advanced Claude.**

#### Quick Start - Any Provider
```bash
# Stage your changes and generate commit message
git add .
oco                   # Generate and commit with current provider

# Dry run (preview without committing)
oco --dry-run        # See what message would be generated
```

#### Provider Management (Core Feature)
```bash
# Switch between providers
oco-local            # Switch to Ollama → tavernari/git-commit-message:latest
oco-cloud            # Switch to OpenAI → gpt-4o-mini  
oco-claude           # Switch to Claude → claude-3-5-haiku-20241022
oco-provider         # Full provider management interface

# Provider status and health
oco-check            # Comprehensive health check for current provider
oco-provider status  # Detailed provider information and diagnostics

# Setup commands
oco-provider setup   # Interactive API key configuration (OpenAI/Claude)
```

#### Local Profile Selection
```bash
# Inspect or switch the local Ollama-backed profiles used by OpenCommit
oco-profile          # Show current provider/model + commit/general profiles
oco-profile status
oco-profile commit   # Reset to the declarative commit profile
oco-profile general  # Use the lightweight general local profile
oco-profile default  # Alias for commit
```

#### Core OpenCommit Commands
```bash
# Main commands (work with any provider)
oco                   # Generate commit message (alias: opencommit)
oc                    # Short alias for opencommit

# Git hook integration  
oco-hook-enable       # Enable automatic commit message generation
oco-hook-disable      # Disable git hook integration

# Configuration and diagnostics
oco-config           # View/edit opencommit settings
oco-config-get       # Show current configuration
```

#### Conventional Commit Types (Work with All Providers)
```bash
# Generate commits with specific types
oco-feat             # feat: commit message
oco-fix              # fix: commit message  
oco-docs             # docs: commit message
oco-style            # style: commit message
oco-refactor         # refactor: commit message
oco-test             # test: commit message
oco-chore            # chore: commit message
```

#### Provider-Specific Features

##### 🏠 Ollama (Local Provider)
```bash
# Switch to local provider
oco-local                    # Automatically sets model: tavernari/git-commit-message:latest

# Configuration:
# - API URL: http://127.0.0.1:11434/api/chat (default local endpoint)
# - Default Model: tavernari/git-commit-message:latest (commit-optimized)
# - Shared local profiles: commit / general
# - Cost: 100% Free
# - Privacy: 100% Local (never leaves your machine)
# - Speed: 2-3 seconds (varies by model size)
```

##### ☁️ OpenAI (Cloud Provider)
```bash
# Switch to OpenAI provider
oco-cloud                    # Automatically sets model: gpt-4o-mini

# Configuration:
# - API URL: https://api.openai.com/v1
# - Default Model: gpt-4o-mini (cost-effective)
# - Alternative: gpt-4o (premium quality)
# - Cost: ~$0.01 per commit message
# - Privacy: Data sent to OpenAI
# - Speed: ~2 seconds
# - API Key: Auto-loaded from SOPS encrypted secrets
```

##### 🧠 Claude (Advanced Provider)
```bash
# Switch to Claude provider 
oco-claude                   # Automatically sets model: claude-3-5-haiku-20241022

# Configuration:
# - API URL: https://api.anthropic.com/v1
# - Default Model: claude-3-5-haiku-20241022 (fast)
# - Alternative: claude-3-5-sonnet-20241022 (advanced reasoning)
# - Cost: ~$0.02 per commit message
# - Privacy: Data sent to Anthropic
# - Speed: ~7 seconds
# - API Key: Auto-loaded from SOPS encrypted secrets
```

#### SOPS Secret Management (Automatic!)
```bash
# API keys are automatically loaded from encrypted secrets
# No manual configuration required!

# To add/update API keys:
sops home/features/secrets/secrets.yaml

# Add these entries:
# openai_api_key: sk-proj-your-openai-key-here
# claude_api_key: sk-ant-your-claude-key-here

# Keys are automatically loaded when switching providers
oco-cloud    # Loads OpenAI key from secrets
oco-claude   # Loads Claude key from secrets
```

#### Performance Comparison
| Provider | Speed | Quality | Cost | Privacy | Best Use Case |
|----------|-------|---------|------|---------|---------------|
| **Ollama** | 2-3s | Very Good | Free | 100% Local | Daily commits, experimentation |
| **OpenAI** | 2s | Excellent | $0.01/commit | Cloud | Production commits, team projects |
| **Claude** | 7s | Advanced | $0.02/commit | Cloud | Complex refactoring, detailed analysis |

#### Optimized Configuration 
Your opencommit system is pre-optimized with:
- **Input Tokens**: 32,768 (4x increase for multi-file context)
- **Output Tokens**: 300 (prevents truncation)
- **Format**: Conventional commits with clear descriptions
- **Language**: English
- **Behavior**: No auto-push, concise messages

### Ollama - Local LLM Server

**Run large language models locally for privacy and offline use.**

#### Service Management
```bash
# Health and status
llm-status           # Check backend health and residency
llm-models           # Show declarative local profiles and install state
llm-doctor           # Check endpoint, installs, cloud-disable state, agent CLI presence
llm-logs             # Tail the Ollama server log

# Model management
llm-pull commit      # Pull tavernari/git-commit-message:latest
llm-pull general     # Pull qwen3:8b-q4_K_M
llm-pull all         # Pull all declared profiles
```

#### Declarative Profiles
```bash
# commit  -> tavernari/git-commit-message:latest via default endpoint (11434)
# general -> qwen3:8b-q4_K_M via default endpoint (11434)
```

#### Interactive Usage
```bash
# Run a declared profile
llm-run general

# One-shot commands
llm-run general "Explain this bash command: ls -la"

# Smoke tests
llm-smoke general
llm-smoke commit
```

#### Service Configuration
- **Host**: `127.0.0.1` (localhost only for security)
- **Default Endpoint**: `11434` with `32768` context
- **Idle Keep-Alive**: `10m`
- **Parallel Requests**: `1`
- **Max Loaded Models**: `1`
- **Queue Limit**: `32`
- **Cloud Features**: disabled via `OLLAMA_NO_CLOUD=1` and `~/.ollama/server.json`
- **Acceleration**: Apple Silicon Metal via the standard Ollama runtime; not forced to CPU-only
- **Models**: Stored in `~/.ollama/models/`
- **Logs**: `~/.ollama/logs/server.log`
- **Keep-alive semantics**: `keep_alive=10m` means 10 minutes after the last completed request, not after service start

#### Agent Config Ownership
- Shared defaults come from `aiAgents`
- Codex shared defaults are rendered to `/etc/codex/managed_config.toml`
- Codex keeps `~/.codex/config.toml` user-owned for trust state and project config layering
- Cursor global MCP config is managed at `~/.cursor/mcp.json`
- Claude Code settings are managed at `~/.claude/settings.json`
- Claude Code global MCPs are merged into the top-level `mcpServers` section of `~/.claude.json`
- Project-specific MCPs should remain project-local:
  - Codex: `.codex/config.toml`
  - Cursor: `.cursor/mcp.json`
  - Claude Code: `.mcp.json`
- MCP transport schema:
  - `type = "http"` uses `url` and optional `headers`
  - `type = "sse"` uses `url` and optional `headers`
  - `type = "stdio"` uses `command`, optional `args`, and optional `env`
  - `targetOverrides.<codex|claude|cursor|vibe|opencode|pi>` customizes one logical server per client
  - `targets = [ ]` opts a server out of native per-client registration entirely -- reachable only via an `aiAgents.mcpProfiles` profile (see below)
- GitHub MCP is HTTP, not stdio. Every client sends the `gh` CLI's own login token via `GITHUB_MCP_TOKEN`, exported from `gh auth token`, so `gh auth login` is the only setup step. Codex and Vibe read it natively (`bearer_token_env_var` / `api_key_env`); Claude Code, Cursor, OpenCode and Pi get an `Authorization` header with an env-var placeholder that each tool expands itself (`${GITHUB_MCP_TOKEN}` for Claude Code and Pi, `${env:GITHUB_MCP_TOKEN}` for Cursor, `{env:GITHUB_MCP_TOKEN}` for OpenCode). OpenCode expands it in its v2 background *service* process: after exporting the variable, run `opencode service restart` from that shell (`opencode-status` explains).

#### MCP Profiles (`aiAgents.mcpProfiles`)
```bash
mcp-profile-status         # Declared profiles, member servers, and which servers are profile-only
mcp-profile-nix-dotfiles   # Stdio endpoint with serena, for this repo
mcp-profile-web            # chrome-devtools + puppeteer, for browser automation
mcp-profile-web-crawl      # crawl4ai, explicit site crawling/extraction
mcp-profile-reverse-engineering   # pyghidra-mcp, headless Ghidra binary analysis
mcp-profile-openai-api     # openaiDeveloperDocs
mcp-profile-scratchpad     # memory
mcp-profile-onboard <profile> [repo-dir]   # Opt a repo into a profile WITHOUT committing that choice (see below)
mcp-profile-onboard atlassian [repo-dir]   # atlassian needs OAuth: direct HTTP entries, no proxy binary (see below)
mcp-profile-onboard-many <profile> <root-dir>   # Batch-onboard every git repo under a directory
mcp-profile-offboard-codex <profile> [repo-dir]   # Remove repo-local Codex profile entry for one repo
mcp-profile-offboard-codex-many <profile> <root-dir>   # Remove repo-local Codex profile entries under a directory
```

- `context7`, `fetch`, `sequential-thinking`, `time`, `github`, and `headroom` are the universal baseline and stay natively registered for every client (`clientTargets` in `hosts/shared/ai-agents-lib.nix`: Codex, Claude Code, Cursor, Vibe, OpenCode, Pi). `codebase-memory` is also natively registered (for all of them except Cursor, which has no project stdio MCP path here) via a wrapper command that resolves a per-repo `CBM_CACHE_DIR` from the git root at spawn time, avoiding global cross-repo graph bleed without any per-repo config.
- `serena`, `chrome-devtools`, `puppeteer`, `crawl4ai`, `pyghidra-mcp`, `atlassian`, `openaiDeveloperDocs`, and `memory` are `targets = [ ]` -- not natively loaded anywhere -- and reachable only through the profile above that carries them.
- `pyghidra-mcp` drives a headless Ghidra install (`ghidra.enable`, default on where nixpkgs' `ghidra` is available) over stdio: no listening socket, no Ghidra GUI extension outside Nix. Its ~25 tools cover decompiling, disassembling, xrefs, and callgraphs for compiled binaries; source-level questions stay with `codebase-memory`, Graphify, or Serena. Run `ghidra-status` for the wiring and `ghidra-doctor` to verify PyGhidra can drive the read-only Nix install.
- `crawl4ai` is profile-only and local tooling is disabled by default. Set `crawl4ai.enable = true`, export `CRAWL4AI_API_TOKEN`, run `crawl4ai-server`, then use `mcp-profile-web-crawl` for crawler-grade site extraction.
- A profile lists only what native registration does not already give every enabled client; an eval-time assertion in `hosts/shared/ai-agents.nix` rejects a second copy.
- FastMCP prefixes tool names with the server name only when a profile has two or more servers (`chrome-devtools_click` in `web`, but `find_symbol` in `nix-dotfiles`). Adding a second server to a one-server profile renames its tools, so update the client allow/deny rules in the same change. See [FastMCP `MCPConfigTransport`](https://github.com/PrefectHQ/fastmcp/blob/v4.2.11/docs/python-sdk/fastmcp-client-transports-config.mdx).
- Each `mcp-profile-<name>` binary is a FastMCP proxy (`home/features/ai/mcp-profiles.nix`, `uv run --locked` since FastMCP isn't in nixpkgs; every Python dependency is pinned by hash in `home/features/ai/mcp-profile-gateway.py.lock`, re-locked by `scripts/lock-mcp-gateway.sh`) spawned fresh per invocation and exited after -- never a persistent or shared process, so unrelated repos/sessions never multiplex onto the same Serena workspace, browser session, or other stateful backend.
- Opt a repo in with one committed line in its own project-native MCP config, e.g. `.cursor/mcp.json: { "command": "mcp-profile-nix-dotfiles" }` (see this repo's own `.cursor/mcp.json`) -- appropriate when the whole team should get that server.
- **Onboarding without committing** (someone else's shared repo, or just a personal preference you don't want to impose on collaborators): `mcp-profile-onboard <profile> [repo-dir]` wires the profile into that repo's own project-native MCP config per client, entirely privately:
  - **Claude Code**: uses `claude mcp add`'s default `local` scope -- stored in `~/.claude.json` keyed by that repo's path, zero repo footprint, nothing to hide.
  - **Cursor / Codex / Vibe / OpenCode / Pi** (no native private-project scope): writes the entry into `.cursor/mcp.json` / `.codex/config.toml` / `.vibe/config.toml` / `.opencode/opencode.json` / `.pi/mcp.json` only when that file is untracked, then keeps it out of git for *this clone only* via `.git/info/exclude` (a per-clone ignore list living inside `.git/` itself; never touches the shared `.gitignore`; invisible to `git status`/diffs/PRs). OpenCode needs version 2 or newer (the `mcp.servers` layout); pi loads its project file once the project is trusted (`/trust`).
- **Tracked project config rule**: if `.cursor/mcp.json`, `.codex/config.toml`, `.vibe/config.toml`, `.opencode/opencode.json`, or `.pi/mcp.json` is already tracked, onboarding refuses to mutate it privately. Commit MCP changes there only when the team should share them; for personal setup, untrack and ignore the file first. Do not use `--skip-worktree` as a privacy boundary.
  - Verified end-to-end: after running it successfully, `git status` in the target repo shows nothing new.
  - Undo: `claude mcp remove <name>`; or remove the line from `.git/info/exclude` and delete the untracked project file.
- **OAuth HTTP servers** (`oauth = true`, today only `atlassian`): the profile proxy cannot log in to them, so such a profile gets no `mcp-profile-<name>` binary, and `mcp-profile-onboard atlassian` writes direct HTTP entries for Codex, Claude Code and Cursor, removes the matching proxy entry, and skips Vibe, OpenCode and Pi. Log in with `codex mcp login atlassian`, `/mcp` in Claude Code, or Cursor's MCP settings.
- `mcp-profile-onboard` now redirects `claude mcp add` away from stdin and caps it with a 15s timeout, so it no longer steals piped repo lists or hangs indefinitely in batch loops.
- Use `mcp-profile-onboard-many <profile> <root-dir>` for safe batch mode. It discovers git repos with `find -print0`, calls `mcp-profile-onboard` with stdin detached, and prints a final `repos/ok/failed` summary.
- Pass `--skip-claude` to either onboarding command when you want repo-local Codex/Cursor/Vibe/OpenCode/Pi wiring only and plan to handle Claude's per-repo local scope separately.
- Use `mcp-profile-offboard-codex` / `mcp-profile-offboard-codex-many` to remove earlier repo-local Codex profile entries when migrating to the stricter policy.
- Codex offboarding is also conservative: if removing the profile entry would empty a tracked `.codex/config.toml`, the helper restores the committed `HEAD` version instead of deleting or blanking the repo-owned file.
- Best practice split:
  Codex: only layer private MCP onto repos that already commit `.codex/config.toml`.
  Claude Code: prefer native `local` scope.
  Cursor / Vibe / OpenCode / Pi: repo-local onboarding remains the practical fallback until they gain a private per-project scope.

#### Serena Code Intelligence
```bash
serena-status          # Check pinned Serena package, MCP contexts, and helper commands
serena-init-lsp        # Explicit first-time setup for Serena's default LSP backend
serena-init-jetbrains  # Explicit setup for the JetBrains backend
serena-claude          # Launch Claude Code with Serena's prompt override
```

- Serena is installed declaratively from the pinned upstream flake input.
- Not natively registered for any client by default (heaviest tool surface + slowest startup of any declared server) -- reachable via the `nix-dotfiles` MCP profile (or any other profile that opts in). See "MCP Profiles" above.
- When rendered by a profile, Serena uses its base `aiAgents.mcpServers.serena` definition with client-specific contexts (Vibe, OpenCode and Pi inherit the `codex` context, since all are terminal CLIs) -- the `targetOverrides` only apply if native per-client rendering is ever turned back on for this server.
- Nix-language navigation requires the `nixd` binary (`home/features/packages.nix`); without it, Serena falls back to weaker structural-only navigation for Nix files.
- Managed Serena MCP launches keep the dashboard enabled but pass `--open-web-dashboard False`, so agents do not open browser tabs on startup.
- Serena is for live symbol-aware code navigation and refactoring. Graphify remains the durable repo graph for architecture, docs/code relationships, and visualizations.
- Do not run `serena setup codex` or `serena setup claude-code` from activation hooks; those mutate user-owned agent config.
- Project-local `.serena/` files and memories are per-repo decisions and should be committed only when that repo explicitly wants them.
- Claude hooks and auto-approval are not enabled globally; use `serena-claude` when Serena adherence matters.

#### Codebase Memory (Code Knowledge Graph)
```bash
codex-ai-status                     # Active Codex MCPs, repo-scoped codebase-memory, Graphify presence
codebase-memory-status              # Global cache plus current repo-scoped cache details
codebase-memory-mcp cli list_projects
codebase-memory-mcp cli search_graph '{"name_pattern": ".*Handler.*"}'
codebase-memory-mcp cli trace_path '{"function_name": "Search", "direction": "both"}'
codebase-memory-mcp config set auto_index false   # opt-out: default is on
```

- Installed declaratively from the pinned upstream flake input (`github:DeusData/codebase-memory-mcp`), built from source — no upstream `install.sh`/`curl | bash` involved.
- The shared `aiAgents` MCP config natively registers it for every client except Cursor. `command` points at `codebaseMemoryScopedWrapper` (`hosts/shared/ai-agents.nix`), not the raw binary — no per-repo onboarding or project MCP config needed.
- Zero LLM tokens for indexing: pure tree-sitter + Hybrid LSP static analysis in a single C binary. Upstream's default graph cache is `~/.cache/codebase-memory-mcp/`; the wrapper instead resolves `~/.cache/codebase-memory-mcp/repos/<slug>-<hash>/` from `git rev-parse --show-toplevel` at spawn time and refuses to start outside a git repo.
- The wrapper sets `auto_index=true` on every start. The global upstream cache may be empty or have `auto_index=false`; that does not mean the current repo's MCP is broken — check the resolved per-repo cache instead (`codex-ai-status` / `codebase-memory-status`).
- `index_repository` requires an **absolute** `repo_path` — a relative path (e.g. `"."`) triggers a documented upstream bug (`store.corrupt`, self-heals by deleting and requiring a re-index).
- Prefer it for structural questions on indexed repos — call graphs (`trace_path`), regex/label search (`search_graph`), dead code, git-diff blast radius (`detect_changes`), and read-only Cypher queries (`query_graph`) — instead of grepping file-by-file. Indexing quality is language-dependent, not model-dependent (no LLM involved at all): Hybrid LSP semantic resolution only covers Python/TS-JS/PHP/C#/Go/C/C++/Java/Kotlin/Rust — Nix-heavy repos (like this one) fall back to structural/tree-sitter-only edges.
- `codebase-memory.nix` contributes a short "use the graph, not broad reads" section to the **global**, cross-repo instructions. Every feature module appends its section to `agentInstructions.text` (`home/features/ai/agent-instructions.nix`), which renders one file, `~/.agents/AGENTS.md`; `~/.codex/AGENTS.md`, `~/.vibe/AGENTS.md`, `~/.config/opencode/AGENTS.md`, `~/.pi/agent/AGENTS.md` and `~/.claude/CLAUDE.md` all link to it.
- We deliberately did **not** run the upstream `install` command's *other* side effects (Claude Code skills + `PreToolUse` hook, Codex `SessionStart` reminder) since those write into **project-local** files (`.claude/settings.json`, `.codex/config.toml` inside each repo) outside Nix's control — same reasoning as Serena above.
- The wrapper never writes into any repo file (tracked or untracked), so it works identically whether a repo ships its own `.codex/config.toml` or has none, with no `git rebase`/checkout risk (`docs/codex-mcp-config-rebase-research-2026.md` covers why that matters).
- Complementary to Graphify, not a replacement: Graphify is the cross-modal (code + docs + papers + media), LLM-driven deep-dive with visual/report artifacts, invoked on demand; `codebase-memory-mcp` is the always-on, free, sub-ms structural backend for routine code navigation.

#### Chonkie RAG Chunking

```bash
chonkie-status # Check uv tool install, extras, wrappers, Headroom port boundary
chonkie-rag-smoke # Local recursive chunking smoke test; no provider call
chonkie-serve --port 8000 # Localhost API wrapper with Headroom port guard
chonkie-update # Manual uv tool upgrade
```

- Installed via `uv tool install "chonkie[cli,semantic,code,api,viz]"`, not `chonkie[all]`.
- Use for explicit RAG ingestion, chunking strategy comparisons, code-aware chunking, and local chunking API experiments.
- Keep Graphify/codebase-memory for repo structure, architecture, call graph, and impact questions.
- No default Headroom tuning: do not set global `OPENAI_BASE_URL` / `OPENAI_API_BASE` for Chonkie. Route provider-backed Chonkie pipelines explicitly.
- Codex and Claude subscription auth remain untouched. Chonkie provider-backed features use provider API SDKs/keys, not ChatGPT or Claude Code subscription entitlements.
- `chonkie-serve` defaults to localhost and refuses Headroom proxy ports.

#### Search-Hit Gating (local decision model)

```bash
llm-pull gate    # One time: install the gate profile's decision model (d1:3b, ~3.7 GB)
hit-gate --query "<query>" < hits.jsonl   # {"title","url","snippet"} per line in, keep/skip JSONL out
hit-gate-status  # Endpoint, model, install state, loaded models
llm-smoke gate   # One typed question against /v1/systemone
```

- Runs on the managed Ollama service (`localAi`), so there is no second daemon, registry, or model store. The model is the `gate` profile in `localAi.profiles`; `llm-models`, `llm-pull`, `llm-status`, and `llm-doctor` report it alongside `commit` and `general`.
- Decision models answer a typed question schema in one forward pass over `POST /v1/systemone`: `choice` questions return `choice`/`probabilities`/`confidence`, `noul` questions return a single probability. They have no chat surface, so `llm-run gate` refuses and points at `hit-gate`.
- `hit-gate` sends a frozen two-question schema (`fetch` choice, `relevant` noul) with the query in the state, so one loaded model serves every query and callers cannot widen the question set.
- It scores result metadata only (title, url, snippet). Validating the content behind a URL belongs to whatever fetches it.
- `hit-gate` drops a hit only when `fetch=skip` and either its confidence reaches `hitGate.skipConfidence` (0.5) or `relevant` is below `hitGate.dropRelevantBelow` (0.1). Expect about 1 s per hit warm. Prefer ranking by `relevant` over dropping when a list is long.
- Ollama's MLX-only decision models (`d3`, `tev1`, `nimble`, `clef`, `pplx-decider`, `strands-decider`, `laya`, `kev`) cannot be used: the binary loads `libmlxc.dylib` dynamically, nixpkgs carries no Apple MLX C library, and the pull fails with "this model requires MLX support". `d1` and `d1-omni` ship GGUF weights and work.

#### AI Usage Reporting
```bash
codeburn                       # Interactive local AI spend dashboard
codeburn overview              # Copy-pasteable usage summary
codeburn compare               # Compare observed model/tool efficiency
codeburn yield                 # Relate spend to nearby git commits
ai-receipt-status              # Local workflow receipt status
ai-receipt-log --kind qa --status pass --summary "..." --evidence "..."  # Log local JSONL receipt
```

- `codeburn` is installed as a declared Homebrew formula on Darwin because no
  nixpkgs package is available.
- Treat CodeBurn's mutating features as explicit review-first actions:
  `codeburn optimize --apply`, `codeburn guard install`, and `codeburn menubar`.
- `ai-receipt-*` stays as local repo-scoped JSONL workflow state and does not
  export spans.

#### Headroom (Context Compression)
```bash
headroom-status                 # Health for every registered proxy, default-routing status, wrapper usage hints
headroom-logs [name]            # Follow one proxy's log (default: shared)
headroom-pause [name]           # Stop one proxy instance (name), or all of them if omitted (opt out -- fails until resumed)
headroom-resume [name]          # Restart one proxy instance (name), or all of them if omitted
```

Claude Code is not routed through Headroom: forcing `ANTHROPIC_BASE_URL` globally would silently disable claude.ai subscription connectors/Remote Control. Plain `claude` always uses the real subscription.

- Installed via `uvx --from "headroom-ai[...]" headroom ...` (no Nix package exists upstream — it's a fast-moving maturin/Rust+Python build with a large optional-ML dependency surface). `uv`/`uvx` resolves a **prebuilt wheel** on this platform, so no Rust toolchain is pulled in.
- Two integration layers, both declarative:
  1. **MCP tools** (`headroom_compress`, `headroom_retrieve`, `headroom_stats`) — registered for every `aiAgents` client (Codex, Claude Code, Cursor, Vibe, OpenCode, Pi) via `aiAgents.mcpServers.headroom`, same `uvx`-on-demand pattern as `context7`/`fetch`/`time`. The agent calls these explicitly to shrink large tool output before reasoning over it.
  2. **A declarative registry of persistent local proxies** (`headroom proxy`, `home/features/ai/headroom.nix`) — launchd agents (macOS only) that start at login and stay up, compressing all traffic routed through them before forwarding to their configured upstream. A single `headroom proxy` instance only forwards OpenAI-shaped traffic to *one* `OPENAI_TARGET_API_URL` (and Anthropic-shaped traffic to *one* upstream), so any two tools needing genuinely different upstreams need their own instance. `headroom.nix` itself has **zero per-tool knowledge** — it's a generic engine that just spins up whatever's declared in `aiAgents.headroom.proxies` (`hosts/shared/ai-agents.nix`), so onboarding a future provider needing its own upstream is exactly one new attrset entry there, never a code change in `headroom.nix`. Today's entries:
     | Entry (`aiAgents.headroom.proxies.<name>`) | launchd label | Port | Upstream | Covers |
     | --- | --- | --- | --- | --- |
     | `shared` | `org.nix-community.home.headroom-proxy-shared` | 8787 | real OpenAI route → real OpenAI (Anthropic route unused, left at Headroom's own default) | Codex (default), Cursor (manual opt-in) |
     | `vibe` | `org.nix-community.home.headroom-proxy-vibe` | 8788 | real OpenAI route → real Mistral Cloud | Vibe |

     Every consumer (`headroom.nix`, `vibe.nix`, `agent-configs.nix`, `claude-code.nix`, `codex.nix`) reads its proxy's address via `aiAgents.headroom.proxies.<name>.url` — single source of truth, no hardcoded ports anywhere else. Check both with `headroom-status` / `curl http://127.0.0.1:8787/health` / `curl http://127.0.0.1:8788/health`.
- **Why no separate "gateway" tool (LiteLLM/Portkey/etc.) was needed**: every one of these tools speaks either Anthropic Messages (Claude Code) or an OpenAI-compatible wire format (everyone else, including Mistral Cloud) — and the Headroom proxy already speaks both on the same port (`/v1/messages`, `/v1/chat/completions`, `/v1/responses`). It **is** the protocol-agnostic gateway; no extra layer needed. What differs per tool is only how each one is told to point at it:
  | Tool | Native override mechanism | Auth preserved? | Default routing |
  | --- | --- | --- | --- |
  | Claude Code | `ANTHROPIC_BASE_URL`/`AUTH_TOKEN`/`API_KEY` env vars | yes — plain `claude` never sets these, so claude.ai subscription login/connectors/Remote Control stay intact | **not routed** (a global override here would count as "another auth source" and silently disable subscription connectors — see `home/features/ai/agent-configs.nix`) |
  | Codex | `openai_base_url` in the managed `config.toml` | yes — keeps ChatGPT sign-in *or* API key on the built-in `openai` provider | **on by default** (compression only) |
  | Vibe | `api_base` on the "mistral" provider entry, guarded `tomlkit` rewrite in `~/.vibe/config.toml` | yes — same `MISTRAL_API_KEY`/`Authorization: Bearer` passthrough | **on by default**, opt out with `headroom-pause vibe` |
  | Cursor | **No config file or env var exists** — Settings ➜ Models ➜ OpenAI API Key ➜ Advanced ➜ Override Base URL | one-time manual step, confirmed by Cursor's own forum/docs; no tool works around this | opt-in (manual) |
- **Codex and Vibe's default routing is fully declarative, no wrapper needed** — both tools' own native base-URL override mechanisms point at a proxy unconditionally for compression, so the plain `codex`/`vibe` commands are compressed automatically with no auth-model change. **Claude Code is not routed** — its config schema has no concept of multiple named providers, so switching providers always means different `ANTHROPIC_*` values at launch, and doing that globally breaks claude.ai subscription auth (see the routing table above).
  - **Codex** already defaulted to real OpenAI (ChatGPT sign-in or API key). The shared proxy's `OPENAI_TARGET_API_URL` is deliberately left untouched (real OpenAI), so Codex's destination and auth are unchanged — just compressed.
  - **Vibe** already defaulted to real Mistral Cloud (`https://api.mistral.ai`) via its `mistral` provider, `api_key_env_var = "MISTRAL_API_KEY"`. Unlike Claude/Codex, Vibe has no config-file/env-var base-URL override — it only ever reads `~/.vibe/config.toml`, which also holds live, interactively-edited user state (model choice, `default_agent`, tool permissions, `/mcp add`-created servers). So the *same* `tomlkit` merge pass that already handles `mcp_servers` (`home/features/ai/vibe.nix`) also rewrites the "mistral" provider's `api_base` to the dedicated Vibe proxy — but only while that field is still holding a value we recognise (the direct Mistral default, or our own proxy URL already); a value you've customized to something else yourself is left alone. End-to-end forwarding to the real Mistral API (route + auth passthrough) was live-verified with a real HTTP request before enabling this by default.
- **`.claude/settings.json` has no single owner.** Not Nix-managed (see `home/features/ai/agent-configs.nix`), and also written directly by third-party installers (e.g. an IDE's own Claude Code plugin/hook installer) and by Claude Code's own CLI/settings persistence — don't assume Nix controls its contents when debugging it.
- **Opting out of default routing**: `headroom-pause` stops every registered proxy; `headroom-pause <name>` (e.g. `headroom-pause vibe`) stops just one — the same, single mechanism for all tools, no per-tool escape-hatch commands. Since Codex/Vibe point at their proxies unconditionally, whichever instance you stop will fail to connect until `headroom-resume [name]` (or a rebuild that removes the routing); `claude` is unaffected.
- Proxy state/logs live at `~/.local/state/headroom/` (`headroom-proxy-<name>.log` per registered instance, e.g. `headroom-proxy-shared.log`, `headroom-proxy-vibe.log`, holding stdout and stderr of the current run; the previous run is kept as `.log.1`); the proxy itself persists savings stats and a size-rotated copy of its log (`logs/proxy-<port>.log`) at `~/.headroom/`.

#### Mistral Vibe
```bash
vibe                # Launch Vibe in the current project (first run prompts for MISTRAL_API_KEY)
vibe --setup        # (Re)configure the API key explicitly
vibe-status         # Managed MCP server list, config path, skills note
```

- Installed from the Homebrew formula `mistral-vibe` on macOS and from nixpkgs on Linux, providing the `vibe` and `vibe-acp` (Agent Client Protocol, for editor/IDE integrations) commands.
- **MCP servers**: the same `aiAgents.mcpServers` set used by Codex (see `targets` defaults and per-server `targets` overrides) is merged declaratively into `~/.vibe/config.toml`'s `mcp_servers` array. Unlike Claude's fully-generated `.claude/settings.json`, this is a **format-preserving merge** — a small `tomlkit`-based Python script (`python3.withPackages` w/ `tomlkit`, run from `home.activation`) parses the existing `config.toml`, replaces only entries whose `name` matches a Nix-managed server, and leaves everything else (model choice, `default_agent`, tool permissions, any server you added yourself via `/mcp add`) untouched. This mirrors `restoreCodexUserConfig`'s surgical-prune approach for Codex, adapted from single-name TOML tables to TOML arrays-of-tables.
- **Skills**: Vibe follows the [Agent Skills spec](https://agentskills.io/specification) and reads `~/.agents/skills/` directly — the exact directory Codex uses (see Caveman below) — so no separate skill install step was needed; Vibe picks up the same skills for free. Project-local `.agents/skills/` and `.vibe/skills/` are also honored in trusted folders.
- **Headroom compression**: on by default (opt-out) via a guarded rewrite of the "mistral" provider's `api_base` in the same `tomlkit` merge pass above — see the Headroom section for the full rationale; opt out with `headroom-pause vibe`, same mechanism Claude/Codex use.
- **Auth**: this repo does not use Vibe's system-managed layer yet (`/etc/mistral-vibe/managed_config.toml`, which ranks above project and user config; see [Admin config](https://docs.mistral.ai/vibe/code/cli/admin-config)), so API key setup stays interactive/manual — `vibe --setup`, the `MISTRAL_API_KEY` env var, or `~/.vibe/.env`.
- **Serena context**: no `targetOverrides.vibe` was added for Serena — Vibe inherits the base `--context=codex` args, since both are terminal-style CLI agents with equivalent tool-schema needs.
- `vibe-status` lists the exact managed server names and the current Headroom routing state, so you can tell a Nix-managed entry apart from anything you've added yourself.

#### OpenCode
```bash
opencode                 # Launch in the current project (v2 talks to a per-user background service)
opencode mcp list        # Configured MCP servers and their connection state for the current directory
opencode service restart # Restart the service, e.g. after exporting an env var it must resolve
opencode-status          # System config path, managed server list, referenced env vars
opencode-breakglass      # Private server that skips ~/.config/opencode/plugins
```

- Installed from nixpkgs and set up as a full `aiAgents` target (`aiAgents.targets.opencode.enable`, `hosts/shared/opencode.nix` + `home/features/ai/opencode.nix`).
- **MCP servers**: rendered into OpenCode's *system* config layer — `/etc/opencode/opencode.json` on NixOS, `/Library/Application Support/opencode/opencode.json` on macOS ([opencode.ai/docs/config #locations](https://opencode.ai/docs/config)) — in the v2 `mcp.servers.<name>` layout: `local` servers as an argv array, `remote` servers with `url`/`headers`, `oauth: false` for header-credentialed ones, `timeout.startup` in milliseconds. That layer has the highest precedence, so a user or project config cannot override or disable a managed entry: to stop one, drop `"opencode"` from its `targets` and rebuild. `~/.config/opencode/opencode.json` stays yours (Nix never writes it). Requires OpenCode 2; evaluation stops with a message on an older nixpkgs.
- **Environment variables**: placeholders are `{env:NAME}` and are resolved by OpenCode's v2 background *service* when it loads the config. After exporting a variable (the login shell exports `GITHUB_MCP_TOKEN` from `gh auth token`), run `opencode service restart` from that shell; `opencode-status` lists every variable the managed file references.
- **Skills**: OpenCode scans `~/.agents/skills/` itself ([opencode.ai/docs/skills #discovery](https://opencode.ai/docs/skills)), the directory Codex, Vibe and Pi already use, so catalog skills need no extra rendering. It scans `~/.claude/skills/` too; where both hold a skill, the `~/.agents/skills` copy wins. Load one in a prompt with `@skill-id`.
- **Instructions**: `~/.config/opencode/AGENTS.md` links to the shared `~/.agents/AGENTS.md`, so OpenCode gets every section the other agents get (caveman, commit workflow, rtk, hit-gate, ...).
- **rtk**: rtk's own OpenCode plugin is linked at `~/.config/opencode/plugins/rtk.ts` and loaded from that directory automatically.
- **Not routed through Headroom**: no base-URL override for OpenCode's provider set has been validated the way Codex's and Vibe's were, so its traffic goes straight to the provider.
- `opencode-breakglass` runs a private server (`--standalone`) with `OPENCODE_CONFIG_DIR` pointed at a scratch copy of `~/.config/opencode` that omits `plugins/` (rtk's and any of your own). The system-level MCP config still applies, like `/etc/codex` does for `codex-breakglass`.

#### Pi
```bash
pi                       # Launch in the current project (first run: /login to a provider)
pi mcp list              # Connect to every configured MCP server and print state, tools, errors
pi-status                # Agent dir, managed server list, skills/instructions/rtk notes
pi-breakglass            # Start with a scratch agent dir that skips the managed mcp.json and extensions
```

- Installed from nixpkgs (`pi-coding-agent`, binary `pi`) and set up as a full `aiAgents` target (`aiAgents.targets.pi.enable`, `home/features/ai/pi.nix`).
- **Agent directory**: `~/.pi/agent` ([docs.pi.dev/latest/configuration](https://docs.pi.dev/latest/configuration)); `PI_CODING_AGENT_DIR` relocates it, which is what `pi-breakglass` uses.
- **MCP servers**: the `pi` targets of `aiAgents.mcpServers` are merged into `~/.pi/agent/mcp.json`'s `mcpServers` object by a `jq` merge run from `home.activation`. pi writes that file too (`/mcp` saves `enabled`/exposure changes) and `pi mcp add` adds your own servers, so the merge replaces exactly the Nix-managed entries, carries over pi's `enabled`/`exposure`/`toolExposure` on them (disabling one in `/mcp` survives a rebuild), leaves everything else alone, and removes a server that was dropped from `targets` (tracked in `~/.pi/agent/.nix-managed-mcp-servers.json`). `startupTimeoutSec` is not mapped: pi's `timeout` is per request, not a startup budget. Server names are restricted to letters, digits, `_` and `-`, and the SSE transport is rejected; both are eval assertions.
- **Tool exposure**: pi's default is `codemode`, meaning MCP tools are reached through its `codemode` script tool rather than declared individually; change a server's `exposure` in `/mcp` if you want its tools declared directly.
- **Skills**: pi reads `~/.agents/skills/` itself (its `docs/skills.md`), so catalog skills need no extra rendering; force one with `/skill:<name>`. Project `.pi/skills/` and `.agents/skills/` load in trusted projects.
- **Instructions**: `~/.pi/agent/AGENTS.md` links to the shared `~/.agents/AGENTS.md`.
- **rtk**: rtk's own Pi extension is linked at `~/.pi/agent/extensions/rtk.ts`, a directory pi loads automatically.
- **Project config**: `.pi/mcp.json` is read only after you trust the project (`/trust`); `mcp-profile-onboard` writes a profile entry there.
- **Not routed through Headroom**, same reason as OpenCode.

#### Skill Catalog Upkeep
```bash
./scripts/check-skill-pins.sh   # Compare pinned skill sources (caveman, mattpocock-skills, gstack, i-have-adhd) with upstream; update-system.sh runs it alongside `nix flake update`
agent-catalog-check             # After a switch: rendered skills exist, match the pinned source, no orphan dirs; lists upstream skills deliberately not onboarded
./scripts/check-config.sh       # Pre-switch: evaluates configs and runs the SkillSpector gate on the candidate catalog; reports are cached per store path (SKILLSPECTOR_NO_CACHE=1 rescans)
```

- Tag and commit pins never move with `nix flake update`, so a lagging pin only shows up in `check-skill-pins.sh`. Bump a tag pin in `flake.nix`, then `nix flake update <input>`.
- Matt Pocock skills follow the pinned release's `.claude-plugin/plugin.json`; caveman skills follow `skills/registry.json` (suite `output` plus `preserved_skill_ids`). Both are derived at eval time, so a bump needs no list edits. Skills upstream adds in other suites stay opt-in and show up under "not onboarded".

#### Caveman Agent Compression
```bash
caveman-status                  # Check pinned skill installs and that each Claude hook is wired exactly once
caveman-upstream-dry-run        # Preview Caveman upstream installer actions
```

- Caveman skills are installed declaratively from the pinned Nix flake input into `~/.claude/skills/`, `~/.agents/skills/` (Codex, Vibe — both follow the [Agent Skills spec](https://agentskills.io/specification)) and `~/.cursor/skills/` (Cursor's own equally-documented global skills location, [cursor.com/docs/skills](https://cursor.com/docs/skills)) — same source, same list, fanned out to every prefix from `hosts/shared/ai-agent-catalog.nix` rather than hand-duplicated. No manifest/registration step needed for either; Cursor's own built-in skills stay separate under `~/.cursor/skills-cursor/`.
- **Full-intensity caveman style is on by default** for Codex, Vibe, OpenCode, Pi and Claude Code — the shared global instructions file (`~/.agents/AGENTS.md`, linked as `~/.codex/AGENTS.md`, `~/.vibe/AGENTS.md`, `~/.config/opencode/AGENTS.md`, `~/.pi/agent/AGENTS.md` and `~/.claude/CLAUDE.md`) gets a short "activate immediately" preamble followed by the pinned `caveman` flake input's own `SKILL.md` embedded **verbatim** (`builtins.readFile`, not a hand-copied paraphrase) — single source of truth, so bumping the flake input is the only thing ever needed to keep the default style current. None of these mutate app-owned settings/MCP state, so — unlike the Claude hook install below — they're safe to enable unconditionally.
- **Cursor is the one exception to "on by default"**: it has no global-rules file Nix can manage — Cursor's own docs/help confirm "User Rules" live only in opaque local settings state (not exported to disk, no `settings.json` key), unlike its file-based Project Rules (`.cursor/rules/*.mdc`) or the skills directory above. So the skill is *available* in Cursor (invoke with `/caveman` or a matching request, exactly like Cursor's own built-in skills) but not forced on-by-default the way it is for the other three. To force it in Cursor too: Cursor Settings ➜ Rules ➜ User Rules, paste a short pointer at the skill (one-time manual step, per-machine, not automatable).
- Say `stop caveman` / `normal mode` to turn it off for the rest of a session (it resumes as the default next session); switch intensity with `/caveman lite|full|ultra` (Codex/Vibe skill invocation) or plain language.
- Caveman's upstream `/caveman` convention is not registered as a current Codex CLI slash command by this declarative setup.
- Claude hooks and the statusline badge are installed from the pinned source (`src/hooks/install.sh`, `caveman.claudeHooks.enable`); a switch re-runs the install when the source or an installed hook file changed, or a hook is missing. A switch also removes the upstream marketplace plugin: it runs a second, unpinned copy of the same hooks, so each event would fire twice. Do not `claude plugin install caveman@caveman` by hand. `caveman-status` flags duplicates.
- `caveman-shrink` and repo-local `--with-init` rules are intentionally not default.

#### Troubleshooting
```bash
# Check service status
llm-status
llm-doctor

# View service logs
llm-logs

# Check disk space (models can be large)
df -h ~/.ollama/
```

#### Local Profile Catalog
| Profile | Model | Use Case | Size |
|--------|-------|----------|------|
| `commit` | `tavernari/git-commit-message:latest` | Fast local commit messages | ~4.4GB |
| `general` | `qwen3:8b-q4_K_M` | Lightweight chat and explanations | ~5.2GB |

**Total if you install all declared local profiles**: about `9.6 GB`

#### Integration Examples
```bash
# Use with opencommit
git add .
oco                  # Uses configured model for commit messages

# Quick model switching for different local tasks
oco-profile general  # Temporarily use the general profile
git add .
oco                  # Generate commit with the general model

oco-profile commit   # Switch back to the default commit profile
```

#### Advanced Configuration
```bash
# Custom model setup for specific projects
echo 'OCO_MODEL="qwen3:8b-q4_K_M"' > .env    # Unmanaged ad hoc model override

# Batch commit with different models
oco-profile commit && git add . && oco        # Use commit-optimized model
oco-profile general && git add . && oco       # Use general-purpose model

# Performance monitoring
time llm-run general "test prompt"
llm-status
```

#### Privacy & Security
- **Local Processing**: All AI processing happens on your machine
- **No API Keys**: No external API calls or data sharing
- **Offline Capable**: Works without internet connection once models are downloaded
- **Data Privacy**: Your code never leaves your machine

---

## 🖥️ Enhanced Tmux

### New Prefix: `Ctrl+A` (instead of Ctrl+B)

### Essential Commands
```bash
# Session management
tmux new-session -s myproject    # Create named session
tmux attach -t myproject         # Attach to session
tmux list-sessions              # List all sessions
tmux kill-session -t myproject  # Kill session

# Your custom function (already configured)
t                               # Fuzzy-find and attach to session
```

### Key Bindings (Prefix = Ctrl+A)
```bash
# Window/Pane Management
Ctrl+A |             # Split horizontally (new!)
Ctrl+A -             # Split vertically (new!)
Ctrl+A c             # Create new window
Ctrl+A &             # Kill window
Ctrl+A x             # Kill pane

# Navigation (No prefix needed!)
Alt + Arrow Keys     # Navigate between panes
Shift + Arrow Keys   # Navigate between windows

# Copy Mode (Vim-style)
Ctrl+A [             # Enter copy mode
v                    # Start selection (in copy mode)
y                    # Copy selection (in copy mode)
Ctrl+A ]             # Paste

# Useful Commands
Ctrl+A r             # Reload tmux config
Ctrl+A z             # Zoom/unzoom current pane
Ctrl+A ,             # Rename window
Ctrl+A $             # Rename session
```

---

## ⚡ Workflow Automation

### Just - Modern Command Runner
```bash
# List available commands
just --list
just -l

# Run commands
just build           # Run build task
just test            # Run test task
just dev             # Run dev server

# Create a justfile example:
# build:
#     echo "Building project..."
#     npm run build
# 
# test:
#     echo "Running tests..."
#     npm test
```

### Hyperfine - Benchmarking
```bash
# Compare command performance
hyperfine 'grep -r "pattern" .' 'rg "pattern"'

# Benchmark with warmup runs
hyperfine --warmup 3 'npm run build'

# Export results
hyperfine --export-markdown results.md 'command1' 'command2'
hyperfine --export-json results.json 'command1' 'command2'

# Multiple runs for statistical accuracy
hyperfine --runs 10 'your-command'
```

---

## 📊 System Monitoring

### Determinate Systems Nix Management

#### Complete System Update Workflow
```bash
# Recommended: Use the comprehensive update script
./scripts/update-system.sh           # Full system update with proper workflow

# Or follow manual steps:
sudo determinate-nixd status         # 1. Check daemon health
sudo determinate-nixd upgrade        # 2. Upgrade Determinate Nix
nix flake update                     # 3. Update configuration inputs
./scripts/update-mcp-runtime-versions.py --write --sync-private-codex  # 3a. Update npm/PyPI MCP runtime pins
sudo darwin-rebuild switch --flake ~/.config/nix-dotfiles --show-trace  # 4. Apply changes
sudo determinate-nixd status         # 5. Verify system health
```

#### Determinate Systems Management
```bash
# Health checks and status
sudo determinate-nixd status          # Overall daemon status and configuration
determinate-nixd version              # Check installed version
sudo determinate-nixd status --verbose  # Detailed status information

# Upgrades and maintenance
sudo determinate-nixd upgrade         # Upgrade to latest version
sudo determinate-nixd upgrade --version v3.6.8  # Upgrade to specific version
sudo determinate-nixd upgrade --check  # Check if upgrade is available

# Daemon management
sudo launchctl kickstart -k system/org.nixos.nix-daemon  # Restart daemon
sudo determinate-nixd restart        # Restart Determinate daemon

# Authentication (FlakeHub integration)
determinate-nixd login                # Login to FlakeHub
determinate-nixd auth logout          # Logout from FlakeHub
sudo determinate-nixd auth reset      # Reset authentication

# Configuration and troubleshooting
cat /etc/nix/nix.conf                # View managed config (read-only)
cat /etc/nix/nix.custom.conf         # View custom config (if exists)
cat hosts/shared/determinate-darwin.nix  # View dotfiles Determinate config (macOS); NixOS hosts: hosts/shared/nix-settings-nixos.nix

# Support and diagnostics
determinate-nixd help                 # Show available commands
determinate-nixd bug "Issue title" "Description"  # File bug report
```

#### Update System Script

**Primary Update Tool:**
```bash
# Complete system update (recommended)
./scripts/update-system.sh

# Explicit mutable Homebrew upgrades for declared packages only
./scripts/update-system.sh --upgrade-brew

# Preview and explicitly prune undeclared Homebrew packages
./scripts/update-system.sh --prune-brew

# Show available options
./scripts/update-system.sh --help

# Preview operations without executing
./scripts/update-system.sh --dry-run
```

**Script Features:**
- ✅ Automated health checks (before/after)
- ✅ Proper Determinate Systems upgrade sequence
- ✅ npm/PyPI MCP runtime pins refreshed before config validation
- ✅ Homebrew defaults to declared package convergence with `--no-upgrade`
- ✅ Explicit `--upgrade-brew` path for mutable declared-only Homebrew upgrades
- ✅ Explicit `--prune-brew` path for destructive Homebrew cleanup
- ✅ Interactive prompts with confirmation
- ✅ Colored output and progress indicators
- ✅ Error handling with rollback instructions
- ✅ Optional cleanup of old generations, Nix store GC, and safe cache pruning
- ✅ Platform detection (macOS/Linux)

#### Update Workflows by Scenario

**Daily/Weekly Updates:**
```bash
./scripts/update-system.sh           # Complete system update
```

**Homebrew Version Updates:**
```bash
./scripts/update-system.sh --upgrade-brew  # Opt into mutable declared-only Brew upgrades
```

**Homebrew Pruning:**
```bash
./scripts/update-system.sh --prune-brew    # Preview and confirm undeclared package cleanup
```

**Configuration-Only Changes:**
```bash
sudo darwin-rebuild switch --flake ~/.config/nix-dotfiles --show-trace
```

**Determinate-Only Upgrade:**
```bash
sudo determinate-nixd upgrade
sudo determinate-nixd status
```

**Emergency Health Check:**
```bash
sudo determinate-nixd status
nix flake check
sudo nix-env --list-generations --profile /nix/var/nix/profiles/system | tail -3
```

### Bottom - Modern System Monitor
```bash
# Start bottom (better than htop)
btm
bottom

# Key bindings in bottom:
# q            - Quit
# /            - Search processes
# dd           - Kill selected process
# Tab          - Switch between widgets
# +/-          - Zoom in/out on graphs
# e            - Expand/collapse process tree
```

### Duf - Disk Usage (Better df)
```bash
# Show disk usage for all mounted filesystems
duf

# Show specific filesystems
duf /home /var

# Hide specific filesystem types
duf --hide-fs tmpfs,devtmpfs

# JSON output
duf --json
```

### Dust - Directory Size (Better du)
```bash
# Show directory sizes in current directory
dust

# Analyze specific directory
dust ~/Projects

# Limit depth
dust -d 3

# Show sizes in different units
dust -b          # Bytes
dust -k          # Kilobytes
dust -m          # Megabytes
dust -g          # Gigabytes

# Number of files to show
dust -n 20
```

### Ncdu - Visual Disk Usage
```bash
# Analyze current directory (interactive)
ncdu

# Analyze specific directory
ncdu ~/Downloads

# Key bindings in ncdu:
# j/k or ↑/↓   - Navigate
# Enter        - Enter directory
# d            - Delete selected item
# g            - Show item graph
# i            - Show item info
# r            - Recalculate
# q            - Quit
```

---

## 🌐 Network Tools

### Bandwhich - Network Usage by Process
```bash
# Show network usage (requires sudo on some systems)
sudo bandwhich

# Show specific interface
bandwhich -i eth0

# Key bindings:
# q            - Quit
# space        - Pause
# tab          - Switch between views
```

### Ngrok - Secure Tunnels
```bash
# Expose local port to internet
ngrok http 3000                    # Expose port 3000
ngrok http 8080                    # Expose port 8080

# With custom subdomain (paid plans)
ngrok http -subdomain=myapp 3000

# TCP tunneling
ngrok tcp 22                       # Expose SSH

# Configuration file at ~/.ngrok2/ngrok.yml
```

### Nmap - Network Discovery
```bash
# Scan local network
nmap 192.168.1.0/24

# Scan specific host
nmap example.com

# Port scan
nmap -p 22,80,443 example.com

# Service detection
nmap -sV example.com

# OS detection
nmap -O example.com
```

---

## 💻 Development Environment

### Mise - Runtime Version Manager
```bash
# Install runtime versions
mise install node@20              # Install Node.js 20
mise install python@3.11          # Install Python 3.11
mise install go@1.21              # Install Go 1.21

# Use specific versions
mise use node@20                  # Use Node 20 in current project
mise use python@3.11              # Use Python 3.11
mise global node@20               # Set global Node version

# List available versions
mise list-remote node             # Available Node versions
mise list node                    # Installed Node versions

# Current versions
mise current                      # Show all current versions

# Configuration
# Create .mise.toml in project root:
# [tools]
# node = "20"
# python = "3.11"
```

### ASDF-VM - Alternative Runtime Manager
```bash
# Add plugins
asdf plugin add nodejs
asdf plugin add python

# Install versions
asdf install nodejs 20.0.0
asdf install python 3.11.0

# Set versions
asdf local nodejs 20.0.0          # For current project
asdf global nodejs 20.0.0         # Globally

# List versions
asdf list nodejs                  # Installed versions
asdf list all nodejs              # Available versions
```

### Mkcert - Local HTTPS Certificates
```bash
# Install local CA
mkcert -install

# Create certificates
mkcert localhost                   # For localhost
mkcert example.local              # For custom domain
mkcert '*.example.local'          # Wildcard certificate

# Multiple domains
mkcert localhost 127.0.0.1 ::1

# Custom certificate authority
mkcert -CAROOT                     # Show CA location
```

---

## 🧪 Code Quality & Testing

### Shellcheck - Shell Script Analysis
```bash
# Check shell script
shellcheck script.sh

# Check with specific shell
shellcheck -s bash script.sh
shellcheck -s zsh script.sh

# Exclude specific warnings
shellcheck -e SC2034 script.sh     # Exclude unused variable warning

# Different output formats
shellcheck -f json script.sh       # JSON output
shellcheck -f gcc script.sh        # GCC-style output

# Check multiple files
shellcheck *.sh
```

### Shfmt - Shell Script Formatter
```bash
# Format and display
shfmt script.sh

# Format in place
shfmt -w script.sh

# Format with specific options
shfmt -i 2 script.sh               # 2-space indentation
shfmt -ci script.sh                # Indent case statements
shfmt -bn script.sh                # Put binary operators at start of line

# Format all shell files
shfmt -w *.sh

# Check if files are formatted
shfmt -d *.sh
```

### Yamllint - YAML Validation
```bash
# Validate YAML file
yamllint config.yaml

# Validate multiple files
yamllint *.yaml *.yml

# Custom config
yamllint -c .yamllint.yaml file.yml

# Different output formats
yamllint -f parsable config.yaml   # Machine-readable format
yamllint -f colored config.yaml    # Colored output

# Disable specific rules
yamllint -d '{extends: default, rules: {line-length: disable}}' file.yml
```

### K6 - Load Testing
```bash
# Run load test
k6 run script.js

# With virtual users and duration
k6 run --vus 10 --duration 30s script.js

# With different stages
k6 run --stage 5m:10 --stage 10m:20 --stage 5m:0 script.js

# Output results
k6 run --out json=results.json script.js
```

---

## 📝 Documentation & Viewing

### Glow - Markdown Viewer
```bash
# View markdown file
glow README.md

# View with pager
glow -p README.md

# View from URL
glow https://raw.githubusercontent.com/user/repo/main/README.md

# Style options
glow -s dark README.md             # Dark theme
glow -s light README.md            # Light theme

# List available styles
glow -l

# Word wrap
glow -w 80 README.md               # Wrap at 80 characters
```

### Tldr - Simplified Man Pages
```bash
# Get quick examples for commands
tldr git
tldr curl
tldr ssh
tldr docker

# Update tldr database
tldr --update

# List all available pages
tldr --list

# Random example
tldr --random

# Different platforms
tldr -p linux git
tldr -p osx git
```

### Tree - Directory Structure
```bash
# Show directory tree
tree

# Limit depth
tree -L 2                          # Show 2 levels deep
tree -L 3 ~/Projects              # Show 3 levels in specific directory

# Show hidden files
tree -a

# Show only directories
tree -d

# Ignore patterns
tree -I 'node_modules|.git'

# File size information
tree -s

# Output to file
tree > directory_structure.txt
```

---

## 🚀 Productivity Utilities

### Tokei - Code Statistics
```bash
# Count lines of code in current directory
tokei

# Specific directory
tokei ~/Projects/myapp

# Specific languages
tokei --type rust
tokei -t javascript -t typescript

# Exclude files/directories
tokei --exclude '*.json' --exclude node_modules

# Output formats
tokei --output json               # JSON output
tokei --output yaml               # YAML output

# Sort by lines of code
tokei --sort code
```

### Procs - Modern Process Viewer
```bash
# Show all processes
procs

# Search processes
procs nginx                       # Show processes containing "nginx"
procs -c cpu                     # Sort by CPU usage
procs -c mem                     # Sort by memory usage

# Tree view
procs --tree

# Show specific columns
procs --only pid,name,cpu,mem

# Watch mode (like top)
procs --watch
```

### Sd - Find and Replace
```bash
# Basic find and replace
sd 'old_text' 'new_text' file.txt

# In-place replacement
sd -p 'old_text' 'new_text' file.txt

# Regular expressions
sd '\b\d{3}-\d{2}-\d{4}\b' '[REDACTED]' file.txt

# Multiple files
sd 'old_text' 'new_text' *.txt

# Preview changes (dry run)
sd 'old_text' 'new_text' file.txt  # Shows changes without applying

# Case insensitive
sd -s 'Old_Text' 'new_text' file.txt
```

### Fd - Fast File Find (Already in shell config)
```bash
# Find files by name
fd pattern

# Find in specific directory
fd pattern ~/Documents

# Find by extension
fd -e js                          # Find JavaScript files
fd -e md -e txt                   # Find markdown and text files

# Include hidden files
fd -H pattern

# Execute command on results
fd -e js -x wc -l                 # Count lines in JS files
```

### Ripgrep - Fast Text Search (Already configured)
```bash
# Search for text
rg pattern

# Search in specific file types
rg pattern -t js                  # Search in JavaScript files
rg pattern -t py                  # Search in Python files

# Case insensitive
rg -i pattern

# Show context
rg -C 3 pattern                   # 3 lines of context
rg -A 2 -B 2 pattern             # 2 lines after and before

# Search and replace preview
rg pattern --replace replacement
```

---

## 🔄 Integration Examples

### Combining Tools for Powerful Workflows

```bash
# Analyze project structure and size
echo "=== Project Overview ===" && \
tree -I 'node_modules|.git' -L 3 && \
echo -e "\n=== Code Statistics ===" && \
tokei

# Git workflow with enhanced tools
lazygit                           # Interactive git management
# Then use your existing git aliases with delta

# System monitoring combination
btm                              # Overall system view
# In another pane: bandwhich      # Network usage
# In another pane: ncdu           # Disk usage

# Development environment setup
mise use node@20 python@3.11     # Set up runtimes
mkcert localhost                  # Create HTTPS cert
ngrok http 3000                   # Expose to internet if needed
```

---

## 💡 Pro Tips

1. **Tmux + Tools**: Use tmux panes to run multiple monitoring tools simultaneously
2. **Aliases**: Create aliases for frequently used commands in your shell config
3. **Hyperfine**: Use for A/B testing different implementations
4. **Mise**: Prefer over nvm/rbenv for consistent cross-language version management
5. **Glow**: Perfect for reading project READMEs without leaving terminal

---

## 🐟 Fish Shell Plugins

The fish shell configuration includes several productivity-enhancing plugins to improve your command line experience.

### Autopair Plugin
```bash
# Automatically closes parentheses, quotes, brackets
echo "hello    # → automatically adds closing quote: echo "hello"
git log --grep=(    # → automatically adds closing paren: git log --grep=()
```

### Done Plugin
```bash
# Get desktop notifications when long-running commands finish
# Automatically triggers for commands taking longer than 5 seconds
npm install           # You'll get a notification when it completes
./long-running-script.sh   # Desktop notification on completion
```

### Sponge Plugin
```bash
# Automatically removes failed commands from history
# Failed commands won't clutter your command history
invalid-command       # This won't appear in your history if it fails
git pus               # Typos that fail are automatically cleaned up
```

### Colored Man Pages
```bash
# All man pages are automatically colorized for better readability
man git               # Color-coded sections and syntax highlighting
man fish              # Better visual hierarchy in documentation
```

### GRC (Generic Colouriser)
```bash
# Automatically colorizes output of common commands
ping google.com       # Colorized ping output
ps aux               # Color-coded process list
df -h                # Colored disk usage
netstat -tuln        # Colored network connections
```

### Forgit Plugin
```bash
# Interactive git commands using fzf - available after shell restart
glo                  # Interactive git log with fzf
gss                  # Interactive git status
gaa                  # Interactive git add
gcf                  # Interactive git checkout file
gbd                  # Interactive git branch delete
grh                  # Interactive git reset HEAD
```

### Plugin-Git 
```bash
# Enhanced git aliases and functions
gs                   # git status
ga                   # git add
gc                   # git commit
gp                   # git push
gl                   # git pull
gco                  # git checkout
```

### Bass Plugin
```bash
# Run bash utilities in fish shell
bass source ~/.bashrc    # Source bash configuration
bass export VAR=value    # Set environment variables bash-style
```

### Foreign-Env Plugin
```bash
# Source bash/zsh environment files
fenv source ~/.bashrc    # Import bash environment
fenv source some-script.sh   # Source bash scripts
```

### Pisces Plugin
```bash
# Smart auto-matching for quotes and brackets
echo "hello    # → closes quote automatically
git log --grep=(  # → adds closing parenthesis
[1, 2, 3    # → completes bracket
```

### Fish Abbreviation Tips Plugin
```bash
# Get helpful tips when typing commands that have shorter abbreviations
docker ps                # → 💡 dps => docker ps
kubectl get pods         # → 💡 kgp => kubectl get pods
lazygit                  # → 💡 lg => lazygit
```

### Custom Abbreviations Available

#### 🐳 Docker & Containers
```bash
d        # docker
dc       # docker-compose
dps      # docker ps
di       # docker images
dcup     # docker-compose up -d
dcdown   # docker-compose down
```

#### ☸️ Kubernetes
```bash
kc       # kubectl
kgp      # kubectl get pods
kgs      # kubectl get services
kgd      # kubectl get deployments
kdp      # kubectl describe pod
kl       # kubectl logs
```

#### 📁 File Operations
```bash
la       # eza -la --icons
lt       # eza --tree --icons
lz       # eza -la --icons | head -20
```

#### 🔍 Search & Find
```bash
rg       # rg --color=always
fd       # fd --color=always
bat      # bat --style=numbers,changes
```

#### 📦 Package Management
```bash
nr       # nix-rebuild
ns       # nix search nixpkgs
nsh      # nix-shell
nb       # nix build
```

#### 🚀 Development
```bash
v        # nvim
lg       # lazygit
t        # tmux
ta       # tmux attach
tn       # tmux new-session
```

#### 🌐 Network & System
```bash
ping     # ping -c 4
ports    # netstat -tuln
myip     # curl -s ifconfig.me
```

#### 📊 System Monitoring
```bash
btm      # btm --color always
htop     # btm (aliased to bottom)
df       # duf
du       # dust
ps       # procs
```

### Enhanced Features Summary

🔍 **Better Navigation**
- `fzf-fish`: Enhanced fuzzy finding for files, history, processes
- Interactive command history with Ctrl+R

🧠 **Smart Productivity** 
- `autopair`: Auto-close brackets, quotes, parentheses
- `pisces`: Advanced bracket/quote matching
- `sponge`: Auto-remove failed commands from history
- `fish-abbreviation-tips`: Shows helpful tips for available abbreviations

🎨 **Visual Improvements**
- `colored-man-pages`: Colorized documentation

🔧 **Git Workflow**
- `forgit`: Interactive git with fzf integration
- `plugin-git`: Comprehensive git aliases

🚀 **Environment Integration**
- `bass`: Run bash utilities seamlessly
- `foreign-env`: Import bash/zsh configurations

*This cheatsheet covers the enhanced tools added to your nix-dotfiles configuration. All tools are installed and ready to use in your development environment.* 
