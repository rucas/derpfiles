# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{
  pkgs,
  config,
  lib,
  ...
}:

{
  imports = [
    ./hardware-configuration.nix
    ./disko.nix
    ./secrets.nix
    ../../nixos/adguard
    ../../nixos/ssh
    ../../nixos/tailscale
    ../../nixos/unlockr
    ../../nixos/caddy
    ../../nixos/postgresql
    ../../nixos/home-assistant
    ../../nixos/dynamicdns
    ../../nixos/zwave-js-ui
    ../../nixos/mosquitto
    ../../nixos/esphome
    ../../nixos/uptime-kuma
    ../../nixos/grafana
    ../../nixos/prometheus
    ../../nixos/loki
    ../../nixos/alloy
    ../../nixos/changedetection-io
    ../../nixos/ntfy-sh
    ../../nixos/papra
    ../../nixos/lldap
    ../../nixos/authelia
    ../../nixos/cloudflared
    ../../nixos/actual-budget
    ../../nixos/donetick
    ../../nixos/outline
    ../../nixos/windmill
    ../../nixos/sanoid
    ../../nixos/restic
    ../../nixos/ollama
    ../../nixos/open-webui
    ../../nixos/searxng
    ../../nixos/crw
    ../../nixos/ytzero
    ../../nixos/mcp-gateway
    ../../nixos/autoupgrade

  ];

  age.secrets = {
    tailscale = {
      file = ./secrets/tailscale.age;
    };

    cloudflare = {
      file = ./secrets/cloudflare.age;
    };
    cloudflare_dynamicdns = {
      file = ./secrets/cloudflare_dynamicdns.age;
    };
    lutron = {
      file = ./secrets/lutron.age;
      path = "/var/lib/hass/lutron.key";
      owner = "hass";
      group = "hass";
    };
    zigbee2mqtt = {
      file = ./secrets/zigbee2mqtt.age;
      path = "/var/lib/zigbee2mqtt/secret.yaml";
      owner = "zigbee2mqtt";
      group = "zigbee2mqtt";
    };
    mosquitto = {
      file = ./secrets/mosquitto.age;
    };
    zwave-js-ui = {
      file = ./secrets/zwave_js_ui.age;
    };
    nix = {
      file = ./secrets/nix.age;
    };
    lldap_key_seed = {
      file = ./secrets/lldap_key_seed.age;
      owner = "lldap";
      group = "lldap";
    };
    lldap_jwt_secret = {
      file = ./secrets/lldap_jwt_secret.age;
      owner = "lldap";
      group = "lldap";
    };
    lldap_ldap_user_pass = {
      file = ./secrets/lldap_ldap_user_pass.age;
      owner = "lldap";
      group = "lldap";
    };
    authelia_jwt_secret = {
      file = ./secrets/authelia_jwt_secret.age;
      owner = config.services.authelia.instances.rucaslab.user;
      inherit (config.services.authelia.instances.rucaslab) group;
    };
    authelia_storage_encryption_key = {
      file = ./secrets/authelia_storage_encryption_key.age;
      owner = config.services.authelia.instances.rucaslab.user;
      inherit (config.services.authelia.instances.rucaslab) group;
    };
    authelia_authentication_backend_ldap_password = {
      file = ./secrets/authelia_authentication_backend_ldap_password.age;
      owner = config.services.authelia.instances.rucaslab.user;
      inherit (config.services.authelia.instances.rucaslab) group;
    };
    authelia_session_secret = {
      file = ./secrets/authelia_session_secret.age;
      owner = config.services.authelia.instances.rucaslab.user;
      inherit (config.services.authelia.instances.rucaslab) group;
    };
    authelia_notifier_smtp_password = {
      file = ./secrets/authelia_notifier_smtp_password.age;
      owner = config.services.authelia.instances.rucaslab.user;
      inherit (config.services.authelia.instances.rucaslab) group;
    };
    grafana = {
      file = ./secrets/grafana.age;
      owner = "grafana";
      group = "grafana";
    };
    grafana_admin_password = {
      file = ./secrets/grafana_admin_password.age;
      owner = "grafana";
      group = "grafana";
    };
    restic-aws-env = {
      file = ./secrets/restic-aws-env.age;
    };
    restic-password = {
      file = ./secrets/restic-password.age;
    };
    papra_env = {
      file = ./secrets/papra_env.age;
      owner = "papra";
      group = "papra";
    };
    scanner_password = {
      file = ./secrets/scanner_password.age;
    };
    cloudflared_tunnel_credentials = {
      file = ./secrets/cloudflared_tunnel_credentials.age;
    };
    authelia_oidc_hmac_secret = {
      file = ./secrets/authelia_oidc_hmac_secret.age;
      owner = config.services.authelia.instances.rucaslab.user;
      inherit (config.services.authelia.instances.rucaslab) group;
    };
    authelia_oidc_jwks_key = {
      file = ./secrets/authelia_oidc_jwks_key.age;
      owner = config.services.authelia.instances.rucaslab.user;
      inherit (config.services.authelia.instances.rucaslab) group;
    };
    authelia_oidc_papra_client_secret = {
      file = ./secrets/authelia_oidc_papra_client_secret.age;
      owner = config.services.authelia.instances.rucaslab.user;
      inherit (config.services.authelia.instances.rucaslab) group;
    };
    authelia_oidc_grafana_client_secret = {
      file = ./secrets/authelia_oidc_grafana_client_secret.age;
      owner = config.services.authelia.instances.rucaslab.user;
      inherit (config.services.authelia.instances.rucaslab) group;
    };
    grafana_oidc_client_secret = {
      file = ./secrets/grafana_oidc_client_secret.age;
      owner = "grafana";
      group = "grafana";
    };
    unpoller = {
      file = ./secrets/unpoller.age;
      owner = "unpoller-exporter";
      group = "unpoller-exporter";
    };
    actual_budget_oidc_client_secret_env = {
      file = ./secrets/actual_budget_oidc_client_secret_env.age;
      owner = "actual";
      group = "actual";
    };
    authelia_oidc_actual_budget_client_secret = {
      file = ./secrets/authelia_oidc_actual_budget_client_secret.age;
      owner = config.services.authelia.instances.rucaslab.user;
      inherit (config.services.authelia.instances.rucaslab) group;
    };
    outline_oidc_client_secret = {
      file = ./secrets/outline_oidc_client_secret.age;
      owner = "outline";
      group = "outline";
    };
    authelia_oidc_outline_client_secret = {
      file = ./secrets/authelia_oidc_outline_client_secret.age;
      owner = config.services.authelia.instances.rucaslab.user;
      inherit (config.services.authelia.instances.rucaslab) group;
    };
    # NOTE: these stay root-owned — systemd reads EnvironmentFile as root
    # before entering the service sandbox
    open_webui_env = {
      file = ./secrets/open_webui_env.age;
    };
    open_webui_openrouter_env = {
      file = ./secrets/open_webui_openrouter_env.age;
    };
    # Outline OAuth app credentials for the MCP tool server, plus the key its
    # client blob is encrypted with
    open_webui_mcp_env = {
      file = ./secrets/open_webui_mcp_env.age;
    };
    authelia_oidc_open_webui_client_secret = {
      file = ./secrets/authelia_oidc_open_webui_client_secret.age;
      owner = config.services.authelia.instances.rucaslab.user;
      inherit (config.services.authelia.instances.rucaslab) group;
    };
    # SEARX_SECRET_KEY — root-owned for the same reason as open_webui_env above
    searx_env = {
      file = ./secrets/searx_env.age;
    };
    # CRW_RENDERER__CAMOFOX__API_KEY and CAMOFOX_API_KEY — the same token from
    # both ends, so they have to be rotated together
    crw_env = {
      file = ./secrets/crw_env.age;
    };
    camofox_env = {
      file = ./secrets/camofox_env.age;
    };
    # DT_JWT_SECRET and DT_OAUTH2_CLIENT_SECRET; the latter is the plaintext
    # half of authelia_oidc_donetick_client_secret, so they rotate together.
    donetick_env = {
      file = ./secrets/donetick_env.age;
      owner = "donetick";
      group = "donetick";
    };
    authelia_oidc_donetick_client_secret = {
      file = ./secrets/authelia_oidc_donetick_client_secret.age;
      owner = config.services.authelia.instances.rucaslab.user;
      inherit (config.services.authelia.instances.rucaslab) group;
    };
    # Root-owned: systemd reads it before entering the service sandbox. Its
    # AUTHELIA_CLIENT_SECRET is the plaintext half of the digest below, so they
    # rotate together.
    mcp_gateway_env = {
      file = ./secrets/mcp_gateway_env.age;
    };
    authelia_oidc_mcp_client_secret = {
      file = ./secrets/authelia_oidc_mcp_client_secret.age;
      owner = config.services.authelia.instances.rucaslab.user;
      inherit (config.services.authelia.instances.rucaslab) group;
    };
    # The plaintext half of authelia_oidc_ytzero_client_secret, so they rotate
    # together. Root-owned because systemd's LoadCredential reads it as root.
    ytzero_oidc_client_secret = {
      file = ./secrets/ytzero_oidc_client_secret.age;
    };
    authelia_oidc_ytzero_client_secret = {
      file = ./secrets/authelia_oidc_ytzero_client_secret.age;
      owner = config.services.authelia.instances.rucaslab.user;
      inherit (config.services.authelia.instances.rucaslab) group;
    };
  };

  # Bootloader.
  boot = {
    loader = {
      systemd-boot.enable = true;
      efi.canTouchEfiVariables = true;
    };
    # disko generates /dev/disk/by-partlabel/disk-nvme-* paths, but the disk was
    # partitioned manually so those labels don't exist. Override with stable UUIDs.
    initrd.luks.devices = {
      "cryptroot".device = lib.mkForce "/dev/disk/by-uuid/9a689bcd-65b3-4228-bb15-19bb42bf117a";
      "cryptswap".device = lib.mkForce "/dev/disk/by-uuid/2da48510-45d3-40c0-ac58-1a10c28c424f";
    };
    # zfs settings...
    supportedFilesystems = [ "zfs" ];
    zfs.forceImportRoot = false;
  };
  # Keyfile for swap LUKS auto-unlock (automatically embedded by systemd-cryptsetup via disko)
  fileSystems."/boot".device = lib.mkForce "/dev/disk/by-uuid/2DCD-7A19";
  networking = {
    hostId = "e0f98e67";
    hostName = "rucaslab";
    networkmanager.enable = true;
  };

  services = {
    rucaslab = {
      enable = true;
      serverIP = "192.168.1.136";
      golinks = [
        {
          name = "home";
          url = "https://home.rucaslab.com";
          description = "Home Assistant";
        }
        {
          name = "grafana";
          url = "https://grafana.rucaslab.com";
          description = "Metrics and dashboards";
        }
        {
          name = "budget";
          url = "https://budget.rucaslab.com";
          description = "Actual Budget";
        }
        {
          name = "wiki";
          url = "https://wiki.rucaslab.com";
          description = "Outline wiki";
        }
        {
          name = "status";
          url = "https://status.rucaslab.com";
          description = "Uptime Kuma";
        }
        {
          name = "docs";
          url = "https://docs.rucaslab.com";
          description = "Papra";
        }
        {
          name = "adguard";
          url = "https://adguard.rucaslab.com";
          description = "AdGuard Home";
        }
        {
          name = "auth";
          url = "https://auth.rucaslab.com";
          description = "Authelia";
        }
        {
          name = "esphome";
          url = "https://esphome.rucaslab.com";
          description = "ESPHome";
        }
        {
          name = "zigbee";
          url = "https://zigbee.rucaslab.com";
          description = "Zigbee2MQTT";
        }
        {
          name = "zwave";
          url = "https://zwave.rucaslab.com";
          description = "Z-Wave JS UI";
        }
        {
          name = "changedetection";
          url = "https://changedetection.rucaslab.com";
          description = "ChangeDetection.io";
        }
        {
          name = "unifi";
          url = "https://unifi.rucaslab.com";
          description = "UniFi";
        }
        {
          name = "windmill";
          url = "https://windmill.rucaslab.com";
          description = "Windmill";
        }
        {
          name = "ollama";
          url = "https://ollama.rucaslab.com";
          description = "Ollama";
        }
        {
          name = "ai";
          url = "https://ai.rucaslab.com";
          description = "Open WebUI";
        }
        {
          name = "search";
          url = "https://search.rucaslab.com";
          description = "SearXNG";
        }
        {
          name = "youtube";
          url = "https://youtube.rucaslab.com";
          description = "YT Zero";
        }
        {
          name = "ntfy";
          url = "https://ntfy.rucaslab.com";
          description = "ntfy-sh";
        }
        {
          name = "lldap";
          url = "https://lldap.rucaslab.com";
          description = "LLDAP";
        }
      ];
    };
    zfs = {
      autoScrub = {
        enable = true;
        interval = "weekly";
      };
      # Snapshots are managed by Sanoid (nixos/sanoid/default.nix).
      # TODO: add Syncoid replication to a ZFS NAS when available.
      autoSnapshot.enable = false;
    };
    xserver = {
      xkb = {
        layout = "us";
        variant = "";
        options = "ctrl:swapcaps";
      };
    };
  };

  # a single runaway service filled 4G and burned a core on journald; cap the blast radius
  services.journald.settings.Journal = {
    SystemMaxUse = "2G";
    RateLimitIntervalSec = "30s";
    RateLimitBurst = 5000;
  };

  systemd.services = {
    adguardhome.serviceConfig = {
      DynamicUser = pkgs.lib.mkForce false;
      User = "adguardhome";
      Group = "adguardhome";
    };
    # NOTE:
    # https://discourse.nixos.org/t/nixos-rebuild-switch-upgrade-networkmanager-wait-online-service-failure/30746/2
    NetworkManager-wait-online.enable = pkgs.lib.mkForce false;
    # Remove StateDirectory for services using ZFS datasets
    prometheus.serviceConfig.StateDirectory = pkgs.lib.mkForce [ ];
    esphome.serviceConfig = {
      StateDirectory = pkgs.lib.mkForce [ ];
      DynamicUser = pkgs.lib.mkForce false;
      User = "esphome";
      Group = "esphome";
    };
    uptime-kuma.serviceConfig = {
      StateDirectory = pkgs.lib.mkForce [ ];
      DynamicUser = pkgs.lib.mkForce false;
      ProtectSystem = pkgs.lib.mkForce false;
      User = "nobody";
      Group = "nogroup";
    };
    ntfy-sh.serviceConfig = {
      StateDirectory = pkgs.lib.mkForce [ ];
      DynamicUser = pkgs.lib.mkForce false;
      ProtectSystem = pkgs.lib.mkForce false;
      User = pkgs.lib.mkForce "ntfy-sh";
      Group = pkgs.lib.mkForce "ntfy-sh";
      ExecStartPre = "+${pkgs.coreutils}/bin/chown -R ntfy-sh:ntfy-sh /var/lib/ntfy-sh";
    };
    lldap.serviceConfig.StateDirectory = pkgs.lib.mkForce [ ];
    papra.serviceConfig.StateDirectory = pkgs.lib.mkForce [ ];
    actual.serviceConfig = {
      StateDirectory = pkgs.lib.mkForce [ ];
      DynamicUser = pkgs.lib.mkForce false;
      User = "actual";
      Group = "actual";
      ExecStartPre = "+${pkgs.coreutils}/bin/chown -R actual:actual /var/lib/actual-budget";
    };
    outline.serviceConfig = {
      StateDirectory = pkgs.lib.mkForce [ ];
      ReadWritePaths = [ "/var/lib/outline" ];
    };
    windmill-server.serviceConfig = {
      StateDirectory = pkgs.lib.mkForce [ ];
      DynamicUser = pkgs.lib.mkForce false;
      User = "windmill";
      Group = "windmill";
    };
    windmill-worker = {
      path = [
        pkgs.python312
        pkgs.gnumake
        pkgs.gcc
        pkgs.bash
        pkgs.coreutils
        pkgs.nodejs
        pkgs.bun
      ];
      environment = {
        HOME = "/var/lib/windmill-worker";
        PLAYWRIGHT_BROWSERS_PATH = "${pkgs.playwright-driver.browsers}";
        WHITELIST_ENVS = "PLAYWRIGHT_BROWSERS_PATH,CATEGORIZER_APP,SYNC_APP,DOOR_CODE_SYNC,PAPRA_SCAN_RENAME";
      };
      serviceConfig = {
        DynamicUser = pkgs.lib.mkForce false;
        User = "windmill";
        Group = "windmill";
      };
    };
    windmill-worker-native = {
      path = [ pkgs.python312 ];
      environment.HOME = "/var/lib/windmill-worker-native";
      serviceConfig = {
        DynamicUser = pkgs.lib.mkForce false;
        User = "windmill";
        Group = "windmill";
      };
    };
  };

  users = {
    users = {
      adguardhome = {
        isSystemUser = true;
        group = "adguardhome";
        uid = 62939;
      };
      actual = {
        isSystemUser = true;
        group = "actual";
      };
      windmill = {
        isSystemUser = true;
        group = "windmill";
      };
      lucas = {
        isNormalUser = true;
        description = "Lucas";
        extraGroups = [
          "networkmanager"
          "wheel"
        ];
        shell = pkgs.zsh;
        # Start user services at boot, not first login: claude-remote-control
        # has to be up for Claude in the cloud to reach this host.
        linger = true;
      };
    };
    groups = {
      adguardhome.gid = 62939;
      actual = { };
      windmill = { };
    };
    defaultUserShell = pkgs.zsh;
  };

  # Set your time zone.
  time.timeZone = "America/Los_Angeles";

  # Select internationalisation properties.
  i18n.defaultLocale = "en_US.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_US.UTF-8";
    LC_IDENTIFICATION = "en_US.UTF-8";
    LC_MEASUREMENT = "en_US.UTF-8";
    LC_MONETARY = "en_US.UTF-8";
    LC_NAME = "en_US.UTF-8";
    LC_NUMERIC = "en_US.UTF-8";
    LC_PAPER = "en_US.UTF-8";
    LC_TELEPHONE = "en_US.UTF-8";
    LC_TIME = "en_US.UTF-8";
  };

  console.useXkbConfig = true;

  # needed for NixOs to set shell to zsh.
  # NOTE: https://nixos.wiki/wiki/Command_Shell
  programs.zsh.enable = true;
  security.sudo.wheelNeedsPassword = false;
  environment.shells = [ pkgs.zsh ];

  nix = {
    settings = {
      sandbox = true;
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      max-jobs = "auto";
      cores = 0;
      substituters = [
        "https://cache.nixos.org/"
        "https://derpfiles.cachix.org"
        "https://nxvm.cachix.org"
      ];
      trusted-public-keys = [
        "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        "derpfiles.cachix.org-1:kgIPfQBZenYGvQr3weMaslNjYtfBUMvE3PU+/+Aur8Q="
        "nxvm.cachix.org-1:r4DyiW3QImNfegin8+kxPDOXYt16k+YDzxHhl+tqfRs="
      ];
    };
    gc = {
      automatic = true;
      randomizedDelaySec = "14m";
      options = "--delete-older-than 10d";
    };
    extraOptions = pkgs.lib.optionalString (builtins.pathExists config.age.secrets.nix.path) ''
      # NOTE: need to run sudo nix flake update to use gh token
      include ${config.age.secrets.nix.path}
    '';
  };

  environment.systemPackages = [
    pkgs.git
    pkgs.vim
  ];

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  # List services that you want to enable:

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "23.05"; # Did you read the comment?
}
