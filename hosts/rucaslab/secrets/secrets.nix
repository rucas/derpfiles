let
  users = {
    personal-5c-nano = "age1yubikey1qw66f5dnzkjawww9rlhk9drce9v2awp7jaxk4uq6mq0lyevj0q67gu99z9j";
    github-actions = "age15rwtta9pketkwxj7gy5altkhlt8phr6w3p40ya4j6ysg9qgpr92smlkq2q";
  };
  system = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIVJRnte7uoSXii9cPSpsvLqSwyzFu0hu5Rn3Mfm7W5d root@rucaslab";
in
{
  "tailscale.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "cloudflare.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "cloudflare_dynamicdns.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "lutron.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];

  "zigbee2mqtt.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "mosquitto.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "zwave_js_ui.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "nix.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "lldap_key_seed.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "lldap_jwt_secret.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "lldap_ldap_user_pass.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "authelia_jwt_secret.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "authelia_storage_encryption_key.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "authelia_authentication_backend_ldap_password.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "authelia_session_secret.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "authelia_notifier_smtp_password.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "grafana.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "grafana_admin_password.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "restic-aws-env.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "restic-password.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "papra_env.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "authelia_oidc_hmac_secret.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "authelia_oidc_jwks_key.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "authelia_oidc_papra_client_secret.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "cloudflared_tunnel_credentials.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "scanner_password.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "authelia_oidc_grafana_client_secret.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "grafana_oidc_client_secret.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "actual_budget_oidc_client_secret_env.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "authelia_oidc_actual_budget_client_secret.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "outline_oidc_client_secret.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "authelia_oidc_outline_client_secret.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "open_webui_env.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "open_webui_openrouter_env.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "open_webui_mcp_env.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "authelia_oidc_open_webui_client_secret.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "unpoller.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "searx_env.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "crw_env.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "camofox_env.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "donetick_env.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "authelia_oidc_donetick_client_secret.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "mcp_gateway_env.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "authelia_oidc_mcp_client_secret.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "ytzero_oidc_client_secret.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
  "authelia_oidc_ytzero_client_secret.age".publicKeys = [
    users.personal-5c-nano
    users.github-actions
    system
  ];
}
