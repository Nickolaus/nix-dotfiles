{ pkgs
, remapKeys
, ...
}: {
  system.defaults.dock = {
    autohide = true;  # Auto-hide dock, show when hovering at bottom edge
    autohide-delay = 0.0;
    autohide-time-modifier = 0.2;
    expose-animation-duration = 0.2;
    tilesize = 48;
    launchanim = false;
    static-only = false;
    showhidden = true;
    show-recents = false;
    show-process-indicators = true;
    orientation = "bottom";
    mru-spaces = false;
    # Mission Control shows the windows AeroSpace parks in a screen corner
    # far too small unless they are grouped by app (AeroSpace guide).
    expose-group-apps = true;
  };
  security.pam.services.sudo_local.touchIdAuth = true;

  system.defaults = {
    NSGlobalDomain.AppleShowAllExtensions = true;
    NSGlobalDomain.NSWindowShouldDragOnGesture = true;
    WindowManager.EnableStandardClickToShowDesktop = false;
    finder.AppleShowAllExtensions = true;
    finder._FXShowPosixPathInTitle = true;
    finder.FXEnableExtensionChangeWarning = false;
  };

  system.defaults.CustomUserPreferences = {
    "com.apple.finder" = {
      ShowExternalHardDrivesOnDesktop = true;
      ShowHardDrivesOnDesktop = true;
      ShowMountedServersOnDesktop = true;
      ShowRemovableMediaOnDesktop = true;
      _FXSortFoldersFirst = true;
      # When performing a search, search the current folder by default
      FXDefaultSearchScope = "SCcf";
    };
    "com.apple.desktopservices" = {
      # Avoid creating .DS_Store files on network or USB volumes
      DSDontWriteNetworkStores = true;
      DSDontWriteUSBStores = true;
    };
    "com.apple.spaces" = {
      # false keeps "Displays have separate Spaces" on: each display has its
      # own Spaces and menu bar, and no window spans two displays. The
      # AeroSpace guide recommends true (one Space for all displays) for
      # more stable focus; true shows the menu bar on the main display only.
      #
      # Equivalent to: defaults write com.apple.spaces spans-displays -bool false && killall SystemUIServer
      # ⚠️ IMPORTANT: Requires logout to take effect after a change
      spans-displays = false;
    };
    "com.apple.AdLib" = {
      allowApplePersonalizedAdvertising = false;
    };
    "com.apple.SoftwareUpdate" = {
      AutomaticCheckEnabled = true;
      ScheduleFrequency = 1;
      AutomaticDownload = 1;
      CriticalUpdateInstall = 0;
    };
    "com.apple.ImageCapture".disableHotPlug = true;
    "com.apple.commerce".AutoUpdate = true;
  };

  # Kiri (cask in modules/darwin/brew) runs linux/amd64 containers and the
  # RUN steps of `docker build --platform linux/amd64` through Rosetta: it
  # shares the host's Linux Rosetta runtime into its VM and registers it as the
  # amd64 binfmt handler at every VM boot. macOS ships without Rosetta, and
  # without it Kiri has no amd64 support at all. extraActivation runs before the
  # Homebrew step, so Rosetta is in place before Kiri first starts. The check
  # tests the exact file Kiri shares, so the step is a no-op once Rosetta is
  # installed. Apple ships no uninstaller for Rosetta: removing this step leaves
  # it installed. A failed install (offline) warns and does not abort the switch.
  system.activationScripts.extraActivation.text = ''
    if [ ! -x /Library/Apple/usr/libexec/oah/RosettaLinux/rosetta ]; then
      echo >&2 "Installing Rosetta for Kiri's linux/amd64 support..."
      /usr/sbin/softwareupdate --install-rosetta --agree-to-license \
        || echo >&2 "warning: Rosetta install failed; Kiri cannot run linux/amd64 images until it succeeds"
    fi
  '';
}
