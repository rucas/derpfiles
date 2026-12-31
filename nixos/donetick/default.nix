{ pkgs, config, ... }:
#
# Donetick — household chore tracker at chores.rucaslab.com.
#
# Auth is Authelia OIDC (client "donetick"); local passwords stay enabled as a
# way in when Authelia is down, but signup is closed. single_circle_instance
# puts every OIDC user in one household circle instead of a personal one.
#
# Not behind Caddy's forward_auth: the PWA and the mobile apps call /api/v1
# with a bearer token, which a forward-auth redirect would break.
let
  port = 2021;
  stateDir = "/var/lib/donetick";
  host = "https://chores.rucaslab.com";
  authelia = "https://auth.rucaslab.com/api/oidc";

  settings = (pkgs.formats.yaml { }).generate "selfhosted.yaml" {
    name = "selfhosted";
    is_done_tick_dot_com = false;
    is_user_creation_disabled = true;
    single_circle_instance = true;

    database = {
      type = "postgres";
      # gorm's postgres driver reads a leading "/" as a socket directory, so
      # this connects over the unix socket and postgres authenticates by peer —
      # the password below is required by the DSN but never checked. Upstream
      # hardcodes TimeZone=Asia/Shanghai in that DSN; it only sets the session
      # zone, every timestamp is written UTC through gorm's NowFunc.
      host = "/run/postgresql";
      port = 5432;
      user = "donetick";
      password = "donetick";
      name = "donetick";
      migration = true;
    };

    # Overridden by DT_JWT_SECRET from the environment file; donetick refuses to
    # start on a secret shorter than 32 characters.
    jwt = {
      secret = "";
      session_time = "168h";
      max_refresh = "1440h";
    };

    server = {
      inherit port;
      read_timeout = "10s";
      write_timeout = "10s";
      rate_period = "60s";
      rate_limit = 300;
      serve_frontend = true;
      serve_swagger = false;
      public_host = host;
      # The PWA is served same-origin; these are for the Android/iOS builds.
      cors_allow_origins = [
        host
        "capacitor://localhost"
        "https://localhost"
        "http://localhost"
      ];
    };

    logging = {
      level = "info";
      encoding = "json";
      development = false;
    };

    scheduler_jobs = {
      due_job = "30m";
      overdue_job = "3h";
      pre_due_job = "3h";
    };

    storage = {
      storage_type = "local";
      base_path = "${stateDir}/assets";
    };

    # client_secret comes from DT_OAUTH2_CLIENT_SECRET.
    oauth2 = {
      name = "Authelia";
      client_id = "donetick";
      client_secret = "";
      auth_url = "${authelia}/authorization";
      token_url = "${authelia}/token";
      user_info_url = "${authelia}/userinfo";
      redirect_url = "${host}/auth/oauth2";
      scopes = [
        "openid"
        "profile"
        "email"
        "groups"
      ];
      # Re-evaluated on every OIDC login, against lldap's cn exactly and
      # case-sensitively. Setting this turns role sync on for everyone: a user
      # outside the group is demoted to member at login, the circle's creator
      # included, so whoever administers chores has to be a member of it.
      # Who may log in at all is the authorization_policy in nixos/authelia.
      admin_groups = [ "donetick-admin" ];
    };

    # Everything else in realtime has a usable default; the origin list has none.
    realtime.allowed_origins = [ host ];
  };

  # Viper resolves ./config/<DT_ENV>.yaml against the working directory, so the
  # unit runs from a store directory shaped that way rather than copying the
  # config into state.
  configRoot = pkgs.runCommand "donetick-config-root" { } ''
    mkdir -p $out/config
    ln -s ${settings} $out/config/selfhosted.yaml
  '';
in
{
  users = {
    users.donetick = {
      isSystemUser = true;
      group = "donetick";
      home = stateDir;
    };
    groups.donetick = { };
  };

  systemd = {
    tmpfiles.rules = [
      "d ${stateDir} 0750 donetick donetick -"
      "d ${stateDir}/assets 0750 donetick donetick -"
    ];

    services.donetick = {
      description = "Donetick chore tracker";
      wantedBy = [ "multi-user.target" ];
      after = [
        "network-online.target"
        "postgresql.target"
      ];
      wants = [
        "network-online.target"
        "postgresql.target"
      ];

      environment = {
        DT_ENV = "selfhosted";
        # Serves /mcp to holders of a Donetick API token; see nixos/mcp-gateway.
        DT_MCP_ENABLED = "true";
      };

      serviceConfig = {
        # DT_JWT_SECRET and DT_OAUTH2_CLIENT_SECRET.
        EnvironmentFile = config.age.secrets.donetick_env.path;
        ExecStart = "${pkgs.donetick}/bin/donetick";
        WorkingDirectory = configRoot;
        User = "donetick";
        Group = "donetick";
        Restart = "on-failure";
        RestartSec = 5;

        ProtectSystem = "strict";
        ProtectHome = true;
        ReadWritePaths = [ stateDir ];
        PrivateTmp = true;
        PrivateDevices = true;
        NoNewPrivileges = true;
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
        ];
        RestrictNamespaces = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
      };
    };
  };

  services.caddy.virtualHosts."chores.rucaslab.com" = {
    extraConfig = ''
      import https-proxy :${toString port}
    '';
  };
}
