{
  config,
  lib,
  pkgs,
  ...
}:
#
# YT Zero — self-hosted YouTube front end at youtube.rucaslab.com.
#
# Its stock player is the YouTube embed, ads included. setup.sql switches every
# profile to "direct", where yt-dlp resolves the video and the server proxies
# it, and turns SponsorBlock on. Live streams and Shorts have no direct mode and
# still use the embed.
#
# Auth is Authelia OIDC (client "ytzero"); who may log in is the
# authorization_policy in nixos/authelia. If a broken login locks everyone out,
# YTZERO_AUTH_DISABLE=1 in the service environment bypasses it.
let
  # 3001 is uptime-kuma, 3002 is crw
  port = 3003;
  stateDir = "/var/lib/ytzero";
  psql = "${config.services.postgresql.package}/bin/psql";
in
{
  users = {
    users.ytzero = {
      isSystemUser = true;
      group = "ytzero";
      home = stateDir;
    };
    groups.ytzero = { };
  };

  systemd = {
    tmpfiles.rules = [ "d ${stateDir} 0750 ytzero ytzero -" ];

    services.ytzero = {
      description = "YT Zero YouTube front end";
      wantedBy = [ "multi-user.target" ];
      after = [
        "network-online.target"
        "postgresql.target"
      ];
      wants = [ "network-online.target" ];
      requires = [ "postgresql.target" ];
      restartTriggers = [ config.age.secrets.ytzero_oidc_client_secret.file ];

      environment = {
        PORT = toString port;
        APP_URL = "https://youtube.rucaslab.com";
        TZ = config.time.timeZone;
        HOME = stateDir;
        # Peer auth over the unix socket, so there is no password
        DATABASE_URL = "postgresql://ytzero@localhost/ytzero?host=/run/postgresql";
        # Every path defaults to a data/ directory beside the source, which is
        # the read-only store. DB_PATH is the SQLite file the schema is
        # bootstrapped from even when postgres is in use.
        DB_PATH = "${stateDir}/db/ytzero.db";
        IMG_CACHE_DIR = "${stateDir}/imgcache";
        AVATAR_DIR = "${stateDir}/avatars";
        DOWNLOADS_DIR = "${stateDir}/downloads";
        DOWNLOAD_COOKIES_DIR = "${stateDir}/download-cookies";
        RESTORE_SESSION_DIR = "${stateDir}/restore-sessions";
        DENO_DIR = "${stateDir}/deno-cache";
        LOG_PATH = "${stateDir}/logs/ytzero.log";
        # Background lookups per 3 minutes. At the default of 20, following two
        # channels was enough for YouTube to start refusing this address.
        DURATION_BATCH_SIZE = "5";
      };

      # YT Zero only takes these settings through its UI, but it re-reads them
      # from postgres every two seconds. They go in once the server is up,
      # because it creates the tables.
      postStart = ''
        for _ in $(seq 60); do
          ${lib.getExe pkgs.curl} -sf -o /dev/null http://127.0.0.1:${toString port}/api/health && break
          sleep 1
        done
        ${psql} -X -q -1 -v ON_ERROR_STOP=1 -d ytzero -f ${./setup.sql}
      '';

      serviceConfig = {
        ExecStart = lib.getExe pkgs.ytzero;
        LoadCredential = "client_secret:${config.age.secrets.ytzero_oidc_client_secret.path}";
        User = "ytzero";
        Group = "ytzero";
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
          # os.networkInterfaces(), used for local discovery
          "AF_NETLINK"
        ];
        RestrictNamespaces = true;
        LockPersonality = true;
        # No MemoryDenyWriteExecute: Bun and Deno both JIT
      };
    };
  };

  services.caddy.virtualHosts."youtube.rucaslab.com" = {
    extraConfig = ''
      import https-proxy :${toString port}
    '';
  };
}
