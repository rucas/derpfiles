{ config, pkgs, ... }:
let
  host = "mcp.rucaslab.com";
  port = 8083;

  python = pkgs.python3.withPackages (ps: [
    ps.cryptography
    ps.mcp
  ]);

  # Flake bumps merge themselves once every host builds, so the tests run as
  # part of the build to stop an incompatible mcp release.
  gateway = pkgs.runCommand "mcp-gateway" { nativeBuildInputs = [ python ]; } ''
    cp ${./gateway.py} gateway.py
    cp ${./test_gateway.py} test_gateway.py
    python -m unittest test_gateway
    install -D gateway.py $out/gateway.py
  '';
in
{
  systemd.services.mcp-gateway = {
    description = "MCP gateway for Claude and ChatGPT";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [
      "network-online.target"
      "lldap.service"
    ];
    restartTriggers = [ config.age.secrets.mcp_gateway_env.file ];

    environment = {
      PUBLIC_URL = "https://${host}";
      PORT = toString port;
      DATABASE = "%S/mcp-gateway/gateway.db";
      AUTHELIA_URL = "https://auth.rucaslab.com";
      LLDAP_URL = "http://localhost:${toString config.services.lldap.settings.http_port}";
      LLDAP_USERNAME = "mcp-gateway";
      DONETICK_URL = "http://localhost:2021";
      OUTLINE_URL = config.services.outline.publicUrl;
    };

    serviceConfig = {
      # ENCRYPTION_KEY, AUTHELIA_CLIENT_SECRET, LLDAP_PASSWORD, OUTLINE_CLIENT_ID
      # and OUTLINE_CLIENT_SECRET.
      EnvironmentFile = config.age.secrets.mcp_gateway_env.path;
      ExecStart = "${python}/bin/python ${gateway}/gateway.py";
      DynamicUser = true;
      StateDirectory = "mcp-gateway";
      StateDirectoryMode = "0700";
      UMask = "0077";
      Restart = "on-failure";
      RestartSec = 5;

      CapabilityBoundingSet = "";
      LockPersonality = true;
      PrivateDevices = true;
      ProtectClock = true;
      ProtectControlGroups = true;
      ProtectHome = true;
      ProtectHostname = true;
      ProtectKernelLogs = true;
      ProtectKernelModules = true;
      ProtectKernelTunables = true;
      ProtectProc = "invisible";
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
      ];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = [ "@system-service" ];
    };
  };

  services = {
    caddy.virtualHosts = {
      # Reachable at home before the tunnel's DNS record exists, and the
      # gateway refuses every path but its own.
      ${host}.extraConfig = ''
        import https-proxy :${toString port}
      '';
      "http://${host}:8880".extraConfig = ''
        reverse_proxy :${toString port}
      '';
    };
    # Public once a DNS record for the host points at this tunnel; until then
    # the wildcard record keeps it on the LAN.
    cloudflared.tunnels."87bf0875-3104-4d3a-9003-348f6fdbf14a".ingress.${host}.service =
      "http://localhost:8880";
  };
}
