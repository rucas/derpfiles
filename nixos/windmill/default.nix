{ pkgs, config, ... }:
let
  workspace = "rucaslab";

  # The scripts depend on @actual-app/api -> better-sqlite3, a Node native addon
  # that does not run under Windmill's bundled Bun runtime. Windmill's //nodejs
  # escape hatch is Enterprise-only, so the scripts are deployed as bash and run
  # with the real `node` binary. Dependencies are pre-built once (with
  # better-sqlite3 compiled from source) and symlinked next to each script's
  # source as its node_modules; ESM ignores NODE_PATH, so adjacency is required.
  # The .ts/.mjs sources stay the single source of truth and run identically in
  # the flake devshell and in Windmill.
  withNodeModules =
    name: files:
    pkgs.runCommand name { } ''
      mkdir -p $out
      ${pkgs.lib.concatStringsSep "\n" (
        pkgs.lib.mapAttrsToList (dest: src: "cp ${src} $out/${dest}") files
      )}
      ln -s ${pkgs.actual-budget-api}/lib/node_modules $out/node_modules
    '';

  categorizerApp = withNodeModules "categorizer-app" {
    "main.ts" = ./scripts/actual_budget_categorizer/main.ts;
    "run.ts" = ./scripts/actual_budget_categorizer/run.ts;
  };

  syncApp = withNodeModules "sync-app" {
    "sync.mjs" = ./scripts/actual_budget_sync/sync.mjs;
  };

  # Python with its libraries pinned here, so the job needs nothing from PyPI
  # at run time. The secret paths and state file are baked in as flags; the
  # Windmill job passes only non-secret settings.
  doorCodeSync =
    let
      inherit (config.services.onepassword-secrets) secrets;
      app = pkgs.writers.writePython3Bin "door-code-sync-unwrapped" {
        libraries = [
          pkgs.python3Packages.bcrypt
          pkgs.python3Packages.websockets
        ];
        flakeIgnore = [ "E501" ];
      } (builtins.readFile ./scripts/door_code_sync/sync.py);
    in
    pkgs.writeShellScript "door-code-sync" ''
      exec ${app}/bin/door-code-sync-unwrapped \
        --lldap-password-file ${secrets.doorCodeSyncLldapPassword.path} \
        --ha-token-file ${secrets.doorCodeSyncHaToken.path} \
        --state-file /var/lib/windmill-worker/door-code-sync/state.json \
        "$@"
    '';

  papraScanRename =
    let
      app = pkgs.writers.writePython3Bin "papra-scan-rename-unwrapped" {
        flakeIgnore = [ "E501" ];
      } (builtins.readFile ./scripts/papra_scan_rename/rename.py);
    in
    pkgs.writeShellScript "papra-scan-rename" ''
      exec ${app}/bin/papra-scan-rename-unwrapped \
        --papra-token-file ${config.services.onepassword-secrets.secrets.papraScanRenameToken.path} \
        "$@"
    '';

  # Imports the rename job, so both judge readability by the same rule. A looser
  # one here would untag scans that the rename job then tags again.
  papraOcrFix =
    let
      app = pkgs.writers.writePython3Bin "papra-ocr-fix-unwrapped" {
        libraries = [
          pkgs.python3Packages.img2pdf
          pkgs.python3Packages.pillow
        ];
        flakeIgnore = [ "E501" ];
      } (builtins.readFile ./scripts/papra_ocr_fix/fix.py);
      renameModule = pkgs.runCommand "papra-scan-rename-module" { } ''
        install -D ${./scripts/papra_scan_rename/rename.py} $out/papra_scan_rename.py
      '';
      tools = pkgs.lib.makeBinPath [
        pkgs.poppler-utils
        pkgs.tesseract
      ];
    in
    pkgs.writeShellScript "papra-ocr-fix" ''
      export PYTHONPATH=${renameModule} PATH=${tools}:$PATH
      exec ${app}/bin/papra-ocr-fix-unwrapped \
        --papra-token-file ${config.services.onepassword-secrets.secrets.papraOcrFixToken.path} \
        "$@"
    '';

  syncScripts = pkgs.runCommand "windmill-scripts" { } ''
    cp -r ${./scripts} $out
  '';
in
{
  services = {
    windmill = {
      enable = true;
      serverPort = 8001;
      baseUrl = "https://windmill.rucaslab.com";
      database = {
        createLocally = true;
        name = "windmill";
        user = "windmill";
      };
    };
    caddy.virtualHosts."windmill.rucaslab.com" = {
      extraConfig = ''
        import auth
        import https-proxy :8001
      '';
    };
  };

  # Store paths to the script "apps" (source + node_modules symlink). Windmill
  # runs jobs with a sanitized env, so these names must also be listed in
  # WHITELIST_ENVS on the worker (see hosts/rucaslab/configuration.nix).
  systemd.services.windmill-worker.environment = {
    CATEGORIZER_APP = categorizerApp;
    SYNC_APP = syncApp;
    DOOR_CODE_SYNC = doorCodeSync;
    PAPRA_SCAN_RENAME = papraScanRename;
    PAPRA_OCR_FIX = papraOcrFix;
  };

  systemd.services.windmill-sync = {
    description = "Sync Windmill scripts from git repo";
    after = [ "windmill-server.service" ];
    requires = [ "windmill-server.service" ];
    wantedBy = [ "multi-user.target" ];
    restartTriggers = [ syncScripts ];

    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "windmill";
      Group = "windmill";
    };

    path = [ pkgs.curl ];

    script = ''
      until curl -sf http://localhost:8001/api/version > /dev/null 2>&1; do
        sleep 2
      done
      ${pkgs.windmill-sync}/bin/windmill-sync ${syncScripts} http://localhost:8001 ${config.services.onepassword-secrets.secrets.windmillApiToken.path} ${workspace}
    '';
  };
}
