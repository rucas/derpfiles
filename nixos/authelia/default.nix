{ config, lib, ... }:
{
  services = {
    redis.servers.authelia.enable = true;
    authelia.instances.rucaslab = {
      enable = true;
      secrets = {
        jwtSecretFile = config.age.secrets.authelia_jwt_secret.path;
        storageEncryptionKeyFile = config.age.secrets.authelia_storage_encryption_key.path;
        sessionSecretFile = config.age.secrets.authelia_session_secret.path;
        oidcHmacSecretFile = config.age.secrets.authelia_oidc_hmac_secret.path;
        oidcIssuerPrivateKeyFile = config.age.secrets.authelia_oidc_jwks_key.path;
      };
      environmentVariables = {
        AUTHELIA_AUTHENTICATION_BACKEND_LDAP_PASSWORD_FILE =
          config.age.secrets.authelia_authentication_backend_ldap_password.path;
        AUTHELIA_NOTIFIER_SMTP_PASSWORD_FILE = config.age.secrets.authelia_notifier_smtp_password.path;
        X_AUTHELIA_CONFIG_FILTERS = "template";
      };
      settings = {
        theme = "auto";
        default_2fa_method = "totp";
        totp.issuer = "authelia.com";
        # NOTE:
        # https://github.com/lldap/lldap/blob/main/example_configs/authelia_config.yml
        authentication_backend = {
          password_reset.disable = false;
          refresh_interval = "1m";
          ldap = {
            implementation = "custom";
            address = "ldap://localhost:3890";
            timeout = "5s";
            start_tls = false;
            base_dn = "dc=rucaslab,dc=com";
            users_filter = "(&({username_attribute}={input})(objectClass=person))";
            additional_groups_dn = "ou=groups";
            groups_filter = "(member={dn})";
            user = "uid=authelia,ou=people,dc=rucaslab,dc=com";
            attributes = {
              display_name = "displayName";
              group_name = "cn";
              mail = "mail";
              username = "uid";
            };
          };
        };
        log.level = "info";
        # notifier.filesystem.filename =
        #  "/var/lib/authelia-rucaslab/notification.txt";
        notifier = {
          disable_startup_check = true;
          smtp = {
            address = "smtp://heracles.mxrouting.net:587";
            username = "bot";
            sender = "bot <bot@rucaslab.com>";
          };
        };
        access_control = {
          default_policy = "deny";
          # We want this rule to be low priority so it doesn't override the others
          rules = lib.mkAfter [
            {
              domain = "*.rucaslab.com";
              policy = "one_factor";
            }
          ];
        };
        storage.postgres = {
          address = "unix:///run/postgresql";
          database = "authelia-rucaslab";
          username = "authelia-rucaslab";
          # NOTE: password is required by authelia but unused — postgres uses peer auth via unix socket
          password = "authelia-rucaslab";
        };
        session = {
          redis = {
            host = "/var/run/redis-authelia/redis.sock";
          };
          cookies = [
            {
              domain = "rucaslab.com";
              authelia_url = "https://auth.rucaslab.com";
              # The period of time the user can be inactive for before the session is destroyed
              inactivity = "1M";
              # The period of time before the cookie expires and the session is destroyed
              expiration = "3M";
              # The period of time before the cookie expires and the session is destroyed
              # when the remember me box is checked
              remember_me = "1y";
            }
          ];
        };
        # Necessary for Caddy integration
        # See https://www.authelia.com/integration/proxies/caddy/#implementation
        server.endpoints.authz.forward-auth.implementation = "ForwardAuth";

        identity_providers.oidc = {
          authorization_policies = {
            # Donetick has no allowed-groups setting of its own — its group
            # mapping only picks a role and never refuses anyone — so access is
            # gated here instead. Outer list is OR, inner is AND.
            donetick = {
              default_policy = "deny";
              rules = [
                {
                  policy = "one_factor";
                  subject = [
                    [ "group:donetick" ]
                    [ "group:donetick-admin" ]
                  ];
                }
              ];
            };
            # Same shape for YT Zero, which would otherwise create a profile for
            # anyone who can sign in.
            ytzero = {
              default_policy = "deny";
              rules = [
                {
                  policy = "one_factor";
                  subject = [
                    [ "group:ytzero" ]
                    [ "group:ytzero-admin" ]
                  ];
                }
              ];
            };
            # This sign-in opens apps to Claude and ChatGPT over the internet,
            # so it takes a second factor. Which apps a person then gets is the
            # gateway's own group check.
            mcp = {
              default_policy = "deny";
              rules = [
                {
                  policy = "two_factor";
                  subject = [
                    [ "group:mcp-outline" ]
                    [ "group:mcp-donetick" ]
                  ];
                }
              ];
            };
          };
          # YT Zero matches profiles on ID token claims only, and Authelia
          # leaves these to the userinfo endpoint by default.
          claims_policies.ytzero.id_token = [
            "preferred_username"
            "name"
            "groups"
          ];
          clients = [
            {
              client_id = "papra";
              client_name = "Papra";
              client_secret = "{{ secret \"${config.age.secrets.authelia_oidc_papra_client_secret.path}\" }}";
              redirect_uris = [ "https://docs.rucaslab.com/api/auth/oauth2/callback/authelia" ];
              scopes = [
                "openid"
                "profile"
                "email"
                "offline_access"
              ];
              grant_types = [
                "authorization_code"
                "refresh_token"
              ];
              response_types = [ "code" ];
              token_endpoint_auth_method = "client_secret_post";
              authorization_policy = "one_factor";
            }
            {
              client_id = "grafana";
              client_name = "Grafana";
              client_secret = "{{ secret \"${config.age.secrets.authelia_oidc_grafana_client_secret.path}\" }}";
              redirect_uris = [ "https://grafana.rucaslab.com/login/generic_oauth" ];
              scopes = [
                "openid"
                "profile"
                "email"
                "groups"
              ];
              grant_types = [
                "authorization_code"
                "refresh_token"
              ];
              response_types = [ "code" ];
              token_endpoint_auth_method = "client_secret_post";
              authorization_policy = "one_factor";
            }
            {
              client_id = "actual-budget";
              client_name = "Actual Budget";
              client_secret = "{{ secret \"${config.age.secrets.authelia_oidc_actual_budget_client_secret.path}\" }}";
              redirect_uris = [ "https://budget.rucaslab.com/openid/callback" ];
              scopes = [
                "openid"
                "profile"
                "email"
              ];
              grant_types = [
                "authorization_code"
                "refresh_token"
              ];
              response_types = [ "code" ];
              token_endpoint_auth_method = "client_secret_basic";
              authorization_policy = "one_factor";
            }
            {
              client_id = "outline";
              client_name = "Outline";
              client_secret = "{{ secret \"${config.age.secrets.authelia_oidc_outline_client_secret.path}\" }}";
              redirect_uris = [ "https://wiki.rucaslab.com/auth/oidc.callback" ];
              scopes = [
                "openid"
                "profile"
                "email"
              ];
              grant_types = [
                "authorization_code"
                "refresh_token"
              ];
              response_types = [ "code" ];
              token_endpoint_auth_method = "client_secret_post";
              authorization_policy = "one_factor";
            }
            {
              client_id = "open-webui";
              client_name = "Open WebUI";
              # NOTE: unlike the clients above this holds a PBKDF2 digest, not the plaintext
              # secret — Authelia deprecated plaintext client secrets. The matching plaintext
              # lives in open_webui_env.age as OAUTH_CLIENT_SECRET.
              client_secret = "{{ secret \"${config.age.secrets.authelia_oidc_open_webui_client_secret.path}\" }}";
              redirect_uris = [ "https://ai.rucaslab.com/oauth/oidc/callback" ];
              scopes = [
                "openid"
                "profile"
                "email"
                "groups"
              ];
              grant_types = [ "authorization_code" ];
              response_types = [ "code" ];
              token_endpoint_auth_method = "client_secret_basic";
              require_pkce = true;
              pkce_challenge_method = "S256";
              authorization_policy = "one_factor";
            }
            {
              client_id = "donetick";
              client_name = "Donetick";
              client_secret = "{{ secret \"${config.age.secrets.authelia_oidc_donetick_client_secret.path}\" }}";
              # Donetick's frontend route; it posts the code to its own backend,
              # which exchanges it at /api/v1/auth/oauth2/callback. The mobile
              # apps run the same flow but come back on their deep link, and
              # send their own redirect_uri along to the exchange.
              redirect_uris = [
                "https://chores.rucaslab.com/auth/oauth2"
                "donetick://auth/oauth2"
                # nixos/mcp-gateway signs in to Donetick for each MCP user the
                # way the mobile apps do.
                "https://mcp.rucaslab.com/oauth/donetick/callback"
              ];
              scopes = [
                "openid"
                "profile"
                "email"
                # Donetick maps these onto circle roles; see oauth2.admin_groups
                # in nixos/donetick.
                "groups"
              ];
              # Donetick exchanges the code once and then issues its own JWT,
              # so it never redeems an OIDC refresh token.
              grant_types = [ "authorization_code" ];
              response_types = [ "code" ];
              token_endpoint_auth_method = "client_secret_post";
              authorization_policy = "donetick";
            }
            {
              client_id = "mcp";
              client_name = "MCP gateway";
              client_secret = "{{ secret \"${config.age.secrets.authelia_oidc_mcp_client_secret.path}\" }}";
              redirect_uris = [ "https://mcp.rucaslab.com/oauth/authelia/callback" ];
              scopes = [
                "openid"
                "profile"
                "email"
              ];
              grant_types = [ "authorization_code" ];
              response_types = [ "code" ];
              token_endpoint_auth_method = "client_secret_post";
              require_pkce = true;
              pkce_challenge_method = "S256";
              # The gateway asks for consent itself, naming Claude or ChatGPT.
              consent_mode = "implicit";
              authorization_policy = "mcp";
            }
            {
              client_id = "ytzero";
              client_name = "YT Zero";
              client_secret = "{{ secret \"${config.age.secrets.authelia_oidc_ytzero_client_secret.path}\" }}";
              redirect_uris = [ "https://youtube.rucaslab.com/api/auth/oidc/callback" ];
              scopes = [
                "openid"
                "profile"
                "email"
                # auth_oidc_admin_group in nixos/ytzero/setup.sql
                "groups"
              ];
              grant_types = [ "authorization_code" ];
              response_types = [ "code" ];
              token_endpoint_auth_method = "client_secret_post";
              require_pkce = true;
              pkce_challenge_method = "S256";
              claims_policy = "ytzero";
              authorization_policy = "ytzero";
            }
          ];
        };
      };
    };

    caddy = {
      virtualHosts = {
        "auth.rucaslab.com" = {
          extraConfig = ''
            import https-proxy :9091
          '';
        };
      };
      # A Caddy snippet that can be imported to enable Authelia in front of a service
      # Taken from https://www.authelia.com/integration/proxies/caddy/#subdomain
      extraConfig = ''
        (auth) {
            forward_auth :9091 {
                uri /api/authz/forward-auth
                copy_headers Remote-User Remote-Groups Remote-Email Remote-Name
            }
        }
      '';
    };
  };

  # NOTE: Give access to redis sock
  users.users.authelia-rucaslab.extraGroups = [ "redis-authelia" ];

  systemd.services.authelia-rucaslab =
    let
      dependencies = [
        "lldap.service"
        "postgresql.service"
        "redis-authelia.service"
      ];

    in
    {
      # Authelia requires LLDAP, PostgreSQL, and Redis to be running
      after = dependencies;
      requires = dependencies;
    };
}
