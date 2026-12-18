{ config
, lib
, pkgs
, ...
}:
let
  cfg = config.homebrew;
  # Same derivation as nix-darwin's own Brewfile, so the store path matches.
  brewfileFile = pkgs.writeText "Brewfile" cfg.brewfile;
  # The check-first activation below reproduces nix-darwin's command only for
  # these onActivation settings; any other combination keeps the upstream one.
  convergeOnly = with cfg.onActivation;
    !autoUpdate && !upgrade && cleanup == "none" && extraFlags == [ ] && extraEnv == { };
in
{
  # nix-darwin runs a full `brew bundle --no-upgrade` on every switch, which
  # walks every tap, formula and cask (5-15 s) even when nothing is missing.
  # Run the ~1 s `brew bundle check` first and install only on a miss.
  system.activationScripts.homebrew.text = lib.mkIf (cfg.enable && convergeOnly) (lib.mkForce ''
    # Homebrew Bundle
    echo >&2 "Homebrew bundle..."
    if [ -f "${cfg.prefix}/bin/brew" ]; then
      brewAsUser() {
        PATH="${cfg.prefix}/bin:${pkgs.mas}/bin:$PATH" sudo --preserve-env=PATH --user=${lib.escapeShellArg cfg.user} --set-home env HOMEBREW_NO_AUTO_UPDATE=1 "$@"
      }
      if brewAsUser brew bundle check --file='${brewfileFile}' --no-upgrade >/dev/null 2>&1; then
        echo >&2 "Homebrew bundle: all declared packages are installed"
      else
        brewAsUser brew bundle --file='${brewfileFile}' --no-upgrade
      fi
    else
      echo -e "\e[1;31merror: Homebrew is not installed, skipping...\e[0m" >&2
    fi
  '');

  # Homebrew configuration for packages not available or problematic in Nix on Darwin
  # Priority: Always try Nix first, use Homebrew as fallback
  # 
  # Use Homebrew when:
  # - Package not available in nixpkgs for Darwin
  # - Package exists but doesn't work properly (GUI apps, system integrations)
  # - Package requires system-level permissions or integrations
  # - Package is proprietary and not redistributable through Nix

  homebrew = {
    enable = true;
    global = {
      autoUpdate = false;
    };
    onActivation = {
      autoUpdate = false;
      cleanup = "none";
      upgrade = false;
    };

    # nix-darwin's cask submodule does not expose Homebrew Bundle's
    # `trusted: true` field. Keep this third-party cask fully qualified and
    # trust only that cask, not the whole tap.
    extraConfig = ''
      cask "TheBoredTeam/boring-notch/boring-notch", trusted: true
      cask "stablyai/orca/orca", trusted: true
      cask "libracoder/kiri/kiri", trusted: true
    '';

    taps = [
      "aws/tap"
      "TheBoredTeam/boring-notch" # Required tap for the fully qualified boring-notch cask
      "stablyai/orca" # Required tap for the fully qualified orca cask (Orca IDE, bundles orca-cli)
      "libracoder/kiri" # Required tap for the fully qualified kiri cask (container runtime)
    ];

    # CLI tools not available or problematic in Nix
    brews = [
      "nx" # Nx CLI via Homebrew; prefer brew for global CLI convenience
      "docker-credential-helper" # Docker credential helper for secure storage of Docker credentials
      "argocd" # Declarative continuous delivery tool for Kubernetes
      "mysql-client" # MySQL client for interacting with MySQL databases
      "television" # Terminal-based TV streaming application
      "angular-cli" # Angular CLI for creating and building Angular projects (not available in nixpkgs)
      "codeburn" # Local AI coding token/cost dashboard; Homebrew formula exists, no nixpkgs package
      "mistral-vibe" # Mistral's coding agent (vibe, vibe-acp); bottled here, while the nixpkgs build needs overrides that miss the cache and compile vibe-rs
    ];

    # GUI applications and system integrations
    casks = [
      "claude" # Claude desktop app; not packaged in nixpkgs, Homebrew cask tracks current releases
      "grok-build-app" # Cursor AI code editor (Homebrew renamed the cask; installs as Grok Build.app); Nix package is broken/unmaintained (v0.47.8), Homebrew provides latest (v2.1.46+)
      "lm-studio" # Local LLM desktop app; Homebrew cask tracks current releases (v0.4.18) vs nixpkgs lmstudio (v0.4.10)
      "utm" # Virtual machine manager for macOS (not available in nixpkgs)
      "android-platform-tools" # Official Android SDK platform-tools; newer than nixpkgs android-tools
      "openmtp" # Android MTP file transfer on macOS; use for phone storage access over USB
      "hammerspoon" # Automation tool for macOS, requires system access
      "alt-tab" # Windows-style Alt+Tab window switcher on its default Option+Tab (Option = PC Alt key, command key on Mac keyboards); needs Accessibility, Screen Recording optional (thumbnails)
      "gitify" # GitHub notifications app for macOS
      "sourcetree" # Git GUI client, not available in nixpkgs
      "babeledit" # Localization editor for translating apps and websites
      "bitwarden" # Password manager desktop app; Homebrew cask tracks current macOS releases
      "steam" # Gaming platform, not properly available in nixpkgs for Darwin
      {
        name = "logi-options+";
        greedy = true; # Include in cask upgrades despite Logitech's auto-updater marker.
      }
      "tigervnc" # VNC client/server app; nixpkgs package is currently marked broken on Darwin
      "ddpm" # Dell Display and Peripheral Manager for Dell monitors and webcams
      "shottr" # Lightweight screenshot tool with URL scheme API support
      "corelocationcli" # CLI tool for accessing Core Location services (requires location permissions)
      "libreoffice" # Free office suite (not available in nixpkgs for Darwin)
      "calibre" # E-book library/metadata management (calibre marked broken in nixpkgs)
      "phpstorm" # PHP IDE
      "discord" # Voice and text chat
      "opencloud" # OpenCloud desktop sync client; not in nixpkgs, Homebrew cask ships the signed upstream pkg
      "ghostty" # GPU-accelerated terminal emulator; nixpkgs ghostty has no darwin platform support
      # Large self-updating apps kept out of Nix: Home Manager copies every
      # Nix app bundle into ~/Applications and re-checksums it on each switch.
      "insomnia" # API client for REST, GraphQL, and gRPC
      "bruno" # Open-source IDE for exploring and testing APIs
      "hoppscotch" # API development ecosystem
      "betterdisplay" # Display management tool for macOS
      "obsidian" # Note-taking
      "spotify" # Music streaming
      "t3-code" # Minimal GUI control plane for AI coding agents (t3.codes)
      "fluidvoice" # Offline voice-to-text dictation app with AI enhancement; not in nixpkgs
      "raycast" # Launcher with a global hotkey, App Intents and Accessibility grants; the cask self-updates in place, so the bundle path stays stable where a nixpkgs store path changes on every upgrade and drops both the LaunchServices registration and the TCC grants
      "chatgpt" # OpenAI ChatGPT desktop app; official Codex-app replacement (codex-app cask deprecated), not in nixpkgs
    ];
  };
}
