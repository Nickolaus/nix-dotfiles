{ config
, pkgs
, lib
, ...
}:
let
  # One sops secret per SSH identity, rendered to the path the ssh_config and
  # git includes already point at. Both sides read the same `file`, so a
  # rotation cannot leave them disagreeing.
  sshKeySecrets = lib.mapAttrs'
    (_name: identity: lib.nameValuePair identity.sopsKey {
      path = "${config.home.homeDirectory}/.ssh/${identity.file}";
      format = "yaml";
      mode = "0600";
    })
    config.sshKeys.identities;

  # Derived, not hand-listed: `//` lets an inline secret silently win over a
  # generated one, which would drop an SSH identity without any error.
  inlineSecrets = {
    openai_api_key = {
      path = "${config.home.homeDirectory}/.config/opencommit/openai_api_key";
      format = "yaml";
      mode = "0600";
    };

    claude_api_key = {
      path = "${config.home.homeDirectory}/.config/opencommit/claude_api_key";
      format = "yaml";
      mode = "0600";
    };

    context7_api_key = {
      path = "${config.home.homeDirectory}/.config/mcp/context7_api_key";
      format = "yaml";
      mode = "0600";
    };

    cloudflare_mcp_token = {
      path = cloudflareMcpTokenPath;
      format = "yaml";
      mode = "0600";
    };

    unifi_mcp_username = {
      path = "${config.home.homeDirectory}/.config/mcp/unifi_username";
      format = "yaml";
      mode = "0600";
    };

    unifi_mcp_password = {
      path = "${config.home.homeDirectory}/.config/mcp/unifi_password";
      format = "yaml";
      mode = "0600";
    };

    proxmox_mcp_config_json = {
      path = "${config.home.homeDirectory}/.config/mcp/proxmox-config.json";
      format = "yaml";
      mode = "0600";
    };

    infisical_universal_auth_client_secret = {
      path = "${config.home.homeDirectory}/.config/mcp/infisical_universal_auth_client_secret";
      format = "yaml";
      mode = "0600";
    };

    resend_api_key = {
      path = "${config.home.homeDirectory}/.config/mcp/resend_api_key";
      format = "yaml";
      mode = "0600";
    };

    grafana_service_account_token = {
      path = "${config.home.homeDirectory}/.config/mcp/grafana_service_account_token";
      format = "yaml";
      mode = "0600";
    };

    homelab_gpg_signing_subkey = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
      format = "yaml";
      mode = "0600";
    };
  };
  shadowedSshKeys =
    lib.intersectLists (lib.attrNames sshKeySecrets) (lib.attrNames inlineSecrets);

  cloudflareMcpTokenPath = "${config.home.homeDirectory}/.config/mcp/cloudflare_mcp_token";
  # GITHUB_MCP_TOKEN is not a sops secret: it is the gh CLI's own login token,
  # read from gh's keyring, so `gh auth login` is the only setup step. The
  # GitHub MCP server in hosts/shared/ai-agents.nix reads it for every client.
  githubMcpTokenCommand = "${pkgs.gh}/bin/gh auth token --hostname github.com";
  ghHostsPath = "${config.xdg.configHome}/gh/hosts.yml";
  launchdMcpEnvNames = [
    "UNIFI_NETWORK_USERNAME"
    "UNIFI_NETWORK_PASSWORD"
    "PROXMOX_MCP_CONFIG"
    "INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET"
    "RESEND_API_KEY"
    "GRAFANA_SERVICE_ACCOUNT_TOKEN"
    "CONTEXT7_API_KEY"
    "CLOUDFLARE_MCP_TOKEN"
    "GITHUB_MCP_TOKEN"
  ];
  launchdMcpEnvNamesShell = lib.concatMapStringsSep " " lib.escapeShellArg launchdMcpEnvNames;
  mcpEnvUnset = pkgs.writeShellScriptBin "hm-unset-mcp-env" ''
    #!${pkgs.bash}/bin/bash
    set -euo pipefail

    for name in ${launchdMcpEnvNamesShell}; do
      /bin/launchctl unsetenv "$name" >/dev/null 2>&1 || true
    done
  '';
  mcpEnvExport = pkgs.writeShellScriptBin "hm-export-mcp-env" ''
    #!${pkgs.bash}/bin/bash
    set -euo pipefail

    trim_secret() {
      ${pkgs.coreutils}/bin/tr -d '\n' < "$1"
    }

    wait_for_secret() {
      local path="$1"
      local attempt

      for attempt in {1..20}; do
        if [[ -s "$path" ]]; then
          return 0
        fi
        ${pkgs.coreutils}/bin/sleep 0.25
      done

      return 1
    }

    set_secret_env() {
      local name="$1"
      local path="$2"

      if ! wait_for_secret "$path"; then
        echo "Skipping $name; secret file is not available yet: $path" >&2
        return 0
      fi

      /bin/launchctl setenv "$name" "$(trim_secret "$path")"
    }

    set_file_env() {
      local name="$1"
      local path="$2"

      if ! wait_for_secret "$path"; then
        echo "Skipping $name; secret file is not available yet: $path" >&2
        return 0
      fi

      /bin/launchctl setenv "$name" "$path"
    }

    set_secret_env UNIFI_NETWORK_USERNAME ${lib.escapeShellArg config.sops.secrets.unifi_mcp_username.path}
    set_secret_env UNIFI_NETWORK_PASSWORD ${lib.escapeShellArg config.sops.secrets.unifi_mcp_password.path}
    set_file_env PROXMOX_MCP_CONFIG ${lib.escapeShellArg config.sops.secrets.proxmox_mcp_config_json.path}
    set_secret_env INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET ${lib.escapeShellArg config.sops.secrets.infisical_universal_auth_client_secret.path}
    set_secret_env RESEND_API_KEY ${lib.escapeShellArg config.sops.secrets.resend_api_key.path}
    set_secret_env GRAFANA_SERVICE_ACCOUNT_TOKEN ${lib.escapeShellArg config.sops.secrets.grafana_service_account_token.path}
    set_secret_env CONTEXT7_API_KEY ${lib.escapeShellArg config.sops.secrets.context7_api_key.path}
    set_secret_env CLOUDFLARE_MCP_TOKEN ${lib.escapeShellArg cloudflareMcpTokenPath}

    if github_mcp_token="$(${githubMcpTokenCommand} 2>/dev/null)" && [[ -n "$github_mcp_token" ]]; then
      /bin/launchctl setenv GITHUB_MCP_TOKEN "$github_mcp_token"
    else
      echo "Skipping GITHUB_MCP_TOKEN; gh is not logged in to github.com" >&2
    fi
  '';
in
{
  imports = [
    ./homelab-gpg-signing.nix
  ];

  assertions = [
    {
      assertion = shadowedSshKeys == [ ];
      message = "sshKeys.identities: sopsKey collides with an inline secret, so the SSH identity would be dropped: "
        + lib.concatStringsSep ", " shadowedSshKeys;
    }
  ];

  sops = {
    # The age identity is a manual bootstrap artifact: sops-nix needs it to
    # decrypt, so Nix cannot place it. Both branches point at the location the
    # sops CLI probes by default on that platform, so `sops` run by hand and
    # sops-nix agree on which key to use.
    age.keyFile =
      if pkgs.stdenv.hostPlatform.isDarwin
      then "${config.home.homeDirectory}/Library/Application Support/sops/age/keys.txt"
      else "${config.home.homeDirectory}/.config/sops/age/keys.txt";

    defaultSopsFile = ./secrets.yaml;

    # SSH identities come from sshKeys; the rest are declared inline.
    secrets = sshKeySecrets // inlineSecrets;
  };

  home.packages = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin [
    mcpEnvUnset
    mcpEnvExport
  ];

  home.file = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    "Library/Logs/mcp-env/.keep".text = "";
  };

  programs.fish.shellInit = ''
    set -l cloudflare_mcp_token_path ${lib.escapeShellArg cloudflareMcpTokenPath}
    if test -r "$cloudflare_mcp_token_path"
      set -gx CLOUDFLARE_MCP_TOKEN (${pkgs.coreutils}/bin/tr -d '\n' < "$cloudflare_mcp_token_path")
    end

    # Inherited from launchd or a parent shell when already set; only the
    # first shell pays for the gh call.
    if not set -q GITHUB_MCP_TOKEN
      set -l github_mcp_token (${githubMcpTokenCommand} 2>/dev/null)
      and set -gx GITHUB_MCP_TOKEN $github_mcp_token
    end
  '';

  home.activation.clearMcpEnvBeforeLaunchAgents = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin
    (lib.hm.dag.entryBefore [ "setupLaunchAgents" ] ''
      ${mcpEnvUnset}/bin/hm-unset-mcp-env
    '');

  home.activation.exportMcpEnv = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin
    (lib.hm.dag.entryAfter [ "sops-nix" "restartManagedOllamaLaunchAgents" ] ''
      ${mcpEnvExport}/bin/hm-export-mcp-env
    '');

  launchd.agents.hm-export-mcp-env = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [ "${mcpEnvExport}/bin/hm-export-mcp-env" ];
      RunAtLoad = true;
      KeepAlive = false;
      WatchPaths = [
        config.sops.secrets.unifi_mcp_username.path
        config.sops.secrets.unifi_mcp_password.path
        config.sops.secrets.proxmox_mcp_config_json.path
        config.sops.secrets.infisical_universal_auth_client_secret.path
        config.sops.secrets.resend_api_key.path
        config.sops.secrets.grafana_service_account_token.path
        config.sops.secrets.context7_api_key.path
        config.sops.secrets.cloudflare_mcp_token.path
        ghHostsPath
      ];
      ProcessType = "Background";
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/mcp-env/launchd.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/mcp-env/launchd.error.log";
      EnvironmentVariables = {
        PATH = "/etc/profiles/per-user/${config.home.username}/bin:/usr/bin:/bin:/usr/sbin:/sbin";
        HOME = config.home.homeDirectory;
      };
    };
  };
}
