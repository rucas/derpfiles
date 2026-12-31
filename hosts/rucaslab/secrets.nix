_: {
  services.onepassword-secrets = {
    enable = true;
    tokenFile = "/etc/opnix-token";

    secrets = {
      homeAssistantMCPToken = {
        reference = "op://Homelab/Home Assistant MCP Token/credential";
        path = "/var/opnix/secrets/ha/token";
        owner = "lucas";
        mode = "0600";
      };
      githubMCPToken = {
        reference = "op://Homelab/GitHub MCP Token/credential";
        path = "/var/opnix/secrets/github/token";
        owner = "lucas";
        mode = "0600";
      };
      windmillMCPToken = {
        reference = "op://Homelab/Windmill MCP Token/credential";
        path = "/var/opnix/secrets/windmill-mcp/token";
        owner = "lucas";
        mode = "0600";
      };
      grafanaMCPToken = {
        reference = "op://Homelab/Grafana MCP Token/credential";
        path = "/var/opnix/secrets/grafana-mcp/token";
        owner = "lucas";
        mode = "0600";
      };
      windmillApiToken = {
        reference = "op://Homelab/Windmill API Token/credential";
        path = "/var/opnix/secrets/windmill/token";
        owner = "windmill";
        mode = "0400";
      };
      # read by the windmill door_code_sync job
      doorCodeSyncLldapPassword = {
        reference = "op://Homelab/lldap windmill/password";
        path = "/var/opnix/secrets/windmill/lldap_password";
        owner = "windmill";
        mode = "0400";
      };
      doorCodeSyncHaToken = {
        reference = "op://Homelab/Home Assistant Windmill Token/credential";
        path = "/var/opnix/secrets/windmill/ha_token";
        owner = "windmill";
        mode = "0400";
      };
      # read by the windmill papra_scan_rename job
      papraScanRenameToken = {
        reference = "op://Homelab/Papra Windmill Token/credential";
        path = "/var/opnix/secrets/windmill/papra_token";
        owner = "windmill";
        mode = "0400";
      };
      # read by the windmill papra_ocr_fix job, which also uploads and deletes
      papraOcrFixToken = {
        reference = "op://Homelab/Papra OCR Fix Token/credential";
        path = "/var/opnix/secrets/windmill/papra_ocr_fix_token";
        owner = "windmill";
        mode = "0400";
      };
    };
  };
}
