{ pkgs
, ...
}: {
  services.aerospace = {
    enable = true;
    # 0.22.0 is the first release that handles macOS native tabs; nixpkgs
    # still ships 0.21.3. Drop this override once nixpkgs reaches 0.22.
    package = pkgs.aerospace.overrideAttrs (old: rec {
      version = "0.22.2-Beta";
      src = pkgs.fetchzip {
        url = "https://github.com/nikitabobko/AeroSpace/releases/download/v${version}/AeroSpace-v${version}.zip";
        hash = "sha256-PbgebZC5nGBblF8GXYKSwKXoHVmeGRRuc/ts4+gpLcE=";
      };
    });

    settings = {
      # Treat macOS native tabs (Ghostty, Finder) as one window instead of one
      # tile per tab. Experimental upstream; needs an AeroSpace restart.
      experimental-native-tabs = true;

      enable-normalization-flatten-containers = true;
      enable-normalization-opposite-orientation-for-nested-containers = true;

      # The mouse follows focus only for keyboard navigation: the focus,
      # focus-monitor and workspace bindings below end in move-mouse. No
      # on-focus-changed callback, so a newly opened window does not pull the
      # mouse. on-focused-monitor-changed is cleared because the nix-darwin
      # module defaults it to move-mouse.
      on-focus-changed = [ ];
      on-focused-monitor-changed = [ ];

      automatically-unhide-macos-hidden-apps = false;

      accordion-padding = 30;
      default-root-container-layout = "tiles";
      default-root-container-orientation = "auto";

      gaps = {
        outer.bottom = 0;
        outer.top = 0;
        outer.left = 1;
        outer.right = 1;
        inner.horizontal = 3;
        inner.vertical = 3;
      };

      # WORKSPACE TO MONITOR ASSIGNMENT
      # Each workspace takes the first monitor in its list that is connected.
      # - Main and built-in: 1-3 on main, 4-5 on built-in.
      # - Main, LG HDR 4K and built-in: 1-3 on main, 4 on built-in, 5 on the
      #   LG HDR 4K.
      # - Built-in alone: all on built-in, which is then main.
      # Windows on the portrait LG HDR 4K stack vertically through
      # default-root-container-orientation = "auto".
      workspace-to-monitor-force-assignment = {
        "1" = "main";
        "2" = "main";
        "3" = "main";
        "4" = [ "built-in" "main" ];
        "5" = [ "LG HDR 4K" "built-in" "main" ];
      };

      key-mapping.preset = "qwerty";
      mode.main.binding = {
        ctrl-1 = [ "workspace 1" "move-mouse monitor-lazy-center" ];
        ctrl-2 = [ "workspace 2" "move-mouse monitor-lazy-center" ];
        ctrl-3 = [ "workspace 3" "move-mouse monitor-lazy-center" ];
        ctrl-4 = [ "workspace 4" "move-mouse monitor-lazy-center" ];
        ctrl-5 = [ "workspace 5" "move-mouse monitor-lazy-center" ];

        ctrl-shift-p = [ "workspace --wrap-around prev" "move-mouse monitor-lazy-center" ];
        ctrl-shift-n = [ "workspace --wrap-around next" "move-mouse monitor-lazy-center" ];

        # Move windows to workspaces and follow
        ctrl-shift-1 = [ "move-node-to-workspace 1" "workspace 1" "move-mouse monitor-lazy-center" ];
        ctrl-shift-2 = [ "move-node-to-workspace 2" "workspace 2" "move-mouse monitor-lazy-center" ];
        ctrl-shift-3 = [ "move-node-to-workspace 3" "workspace 3" "move-mouse monitor-lazy-center" ];
        ctrl-shift-4 = [ "move-node-to-workspace 4" "workspace 4" "move-mouse monitor-lazy-center" ];
        ctrl-shift-5 = [ "move-node-to-workspace 5" "workspace 5" "move-mouse monitor-lazy-center" ];

        # Window focus navigation
        ctrl-left = [ "focus --boundaries-action wrap-around-the-workspace left" "move-mouse window-lazy-center" ];
        ctrl-right = [ "focus --boundaries-action wrap-around-the-workspace right" "move-mouse window-lazy-center" ];
        ctrl-up = [ "focus --boundaries-action wrap-around-the-workspace up" "move-mouse window-lazy-center" ];
        ctrl-down = [ "focus --boundaries-action wrap-around-the-workspace down" "move-mouse window-lazy-center" ];

        # Move windows within workspace
        ctrl-shift-left = "move left";
        ctrl-shift-right = "move right";
        ctrl-shift-up = "move up";
        ctrl-shift-down = "move down";

        # Horizontal monitor management (left/right for multi-monitor setup)
        ctrl-shift-alt-right = "move-node-to-monitor right";
        ctrl-shift-alt-left = "move-node-to-monitor left";

        # Monitor focus switching (horizontal only)
        ctrl-alt-left = [ "focus-monitor left" "move-mouse monitor-lazy-center" ];
        ctrl-alt-right = [ "focus-monitor right" "move-mouse monitor-lazy-center" ];

        # Layout management
        ctrl-shift-space = "layout floating tiling";

        # Manual layout switching shortcuts
        ctrl-t = "layout tiles horizontal vertical"; # Toggle horizontal/vertical tiles

        # System utilities
        ctrl-shift-l = "exec-and-forget pmset displaysleepnow";
        ctrl-shift-q = "close --quit-if-last-window";
        # Alt+F4 as on Windows: close the focused window. macOS Option is the Alt
        # key on the CHERRY PC keyboard and the command key on Mac keyboards.
        alt-f4 = "close";

        # Disable unwanted cmd+letter bindings that conflict with apps
        # cmd-b = []; # Disable default workspace B binding
        # cmd-l = []; # Disable default workspace L binding

        # Mode switching
        # ctrl-r stays free for fzf history search in the shell.
        ctrl-shift-r = "mode resize";
        ctrl-shift-comma = "mode layout";
        ctrl-shift-period = "mode monitor";
      };

      mode.resize.binding = {
        left = "resize width +50";
        right = "resize width -50";
        up = "resize height +50";
        down = "resize height -50";
        # Fine-grained resizing
        shift-left = "resize width +10";
        shift-right = "resize width -10";
        shift-up = "resize height +10";
        shift-down = "resize height -10";
        enter = "mode main";
        esc = "mode main";
      };

      mode.layout.binding = {
        esc = "mode main";
        enter = "mode main";
        r = "flatten-workspace-tree";
        # Window joining
        ctrl-left = "join-with left";
        ctrl-right = "join-with right";
        ctrl-up = "join-with up";
        ctrl-down = "join-with down";
        # Layout presets
        ctrl-s = "layout v_accordion";
        ctrl-w = "layout h_accordion";
        ctrl-e = "layout tiles horizontal vertical";
      };

      # Monitor management mode
      mode.monitor.binding = {
        esc = "mode main";
        enter = "mode main";
        # Move the window to a monitor by its `aerospace list-monitors`
        # number. Home office: 1 built-in, 2 LG HDR WQHD+, 3 LG HDR 4K.
        "1" = "move-node-to-monitor 1";
        "2" = "move-node-to-monitor 2";
        "3" = "move-node-to-monitor 3";
        # Focus monitor directly (horizontal only)
        left = [ "focus-monitor left" "move-mouse monitor-lazy-center" ];
        right = [ "focus-monitor right" "move-mouse monitor-lazy-center" ];
      };

      # App placement rules
      on-window-detected = [
        # PRIMARY CODING APPS
        {
          "if" = {
            "app-id" = "com.todesktop.230313mzl4w4u92"; # Grok Build
          };
          "run" = "move-node-to-workspace 1";
        }
        {
          "if" = {
            "app-id" = "com.apple.dt.Xcode";
          };
          "run" = "move-node-to-workspace 1";
        }
        {
          "if" = {
            "app-id" = "com.jetbrains.PhpStorm";
          };
          "run" = "move-node-to-workspace 1";
        }
        {
          "if" = {
            "app-id" = "com.stablyai.orca";
          };
          "run" = "move-node-to-workspace 1";
        }

        # TERMINALS
        # Ghostty windows can be detected as non-tiling, so tile them
        # explicitly (https://ghostty.org/docs/help/macos-tiling-wms). Its tabs
        # are macOS native tabs, handled by experimental-native-tabs above.
        {
          "if" = {
            "app-id" = "com.mitchellh.ghostty";
          };
          "run" = [ "layout tiling" "move-node-to-workspace 5" ];
        }
        {
          "if" = {
            "app-id" = "com.github.wez.wezterm";
          };
          "run" = "move-node-to-workspace 5";
        }

        # BROWSERS
        {
          "if".app-name-regex-substring = "Google.Chrome";
          "run" = "move-node-to-workspace 1";
        }
        {
          "if" = {
            "app-id" = "app.zen-browser.zen";
          };
          "run" = "move-node-to-workspace 1";
        }
        {
          "if" = {
            "app-id" = "org.mozilla.firefox";
          };
          "run" = "move-node-to-workspace 5";
        }
        {
          "if" = {
            "app-id" = "com.apple.Safari";
          };
          "run" = "move-node-to-workspace 5";
        }

        # COMMUNICATION
        {
          "if" = {
            "app-id" = "com.tinyspeck.slackmacgap";
          };
          "run" = "move-node-to-workspace 4";
        }
        {
          "if" = {
            "app-id" = "com.microsoft.teams2";
          };
          "run" = "move-node-to-workspace 4";
        }

        # UTILITIES
        # Bitwarden is opened briefly to unlock, then closed to the menu bar;
        # float it on the current workspace instead of reflowing the tiles.
        {
          "if" = {
            "app-id" = "com.bitwarden.desktop";
          };
          "run" = "layout floating";
        }
        {
          "if" = {
            "app-id" = "md.obsidian";
          };
          "run" = "move-node-to-workspace 5";
        }
        {
          "if" = {
            "app-id" = "com.apple.ActivityMonitor";
          };
          "run" = "move-node-to-workspace 4";
        }
      ];
    };
  };
}
