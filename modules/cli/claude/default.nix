{
  config,
  lib,
  pkgs,
  inputs,
  osConfig ? null,
  ...
}:

let
  cfg = config.programs.claude-code-custom;

  bundledCommands = {
    note = ./commands/note.md;
    commit = ./commands/commit.md;
    resolve-conflicts = ./commands/resolve-conflicts.md;
    fix-ci = ./commands/fix-ci.md;
  };

  # Whole directories, not single files: a skill may grow references/ beside its
  # SKILL.md, and the module links a directory value through as-is.
  bundledSkills = {
    execute-task = ./skills/execute-task;
    address-review = ./skills/address-review;
    plan-to-jira = ./skills/plan-to-jira;
    shepherd-pr = ./skills/shepherd-pr;
  };

  gradleEnvHook = pkgs.writeShellApplication {
    name = "claude-gradle-sdkman-hook";
    runtimeInputs = [ pkgs.jq ];
    text = builtins.readFile ./gradlew-sdkman-hook.sh;
  };

  temporalCfg = config.programs.claude-code-custom.mcpServers.temporal;

  temporalGeneratedConfig = pkgs.writeText "temporal-mcp.json" (
    builtins.toJSON {
      temporal = {
        inherit (temporalCfg) defaultProfile;
        profiles = lib.mapAttrs (
          _: profile:
          {
            inherit (profile) kind address namespace;
          }
          // lib.optionalAttrs (profile.codecEndpoint != null) { inherit (profile) codecEndpoint; }
        ) temporalCfg.profiles;
      };
      security.codecAllowlist = temporalCfg.codecAllowlist;
    }
  );

  temporalConfigPath =
    if temporalCfg.configFile != null then temporalCfg.configFile else "${temporalGeneratedConfig}";

  # Helper to safely access osConfig secrets
  getSecretPath =
    name:
    if osConfig != null && osConfig ? services.onepassword-secrets.secretPaths.${name} then
      osConfig.services.onepassword-secrets.secretPaths.${name}
    else
      null;

  # Env var → secret name, for each enabled MCP server whose config reads a
  # `${VAR}`. Entries whose secret this host doesn't define drop out.
  secretEnv = lib.filterAttrs (_: path: path != null) (
    lib.mapAttrs (_: getSecretPath) (
      lib.optionalAttrs cfg.mcpServers.buildkite.enable {
        BUILDKITE_MCP_TOKEN = "buildkiteMCPToken";
      }
      // lib.optionalAttrs cfg.mcpServers.github.enable {
        GITHUB_MCP_TOKEN = "githubMCPToken";
      }
      // lib.optionalAttrs cfg.mcpServers.rollbar.enable {
        ROLLBAR_MCP_TOKEN = "rollbarMCPToken";
      }
      // lib.optionalAttrs cfg.mcpServers.jira.enable {
        JIRA_MCP_TOKEN = "jiraMCPToken";
        JIRA_MCP_URL = "jiraMCPUrl";
        JIRA_MCP_USERNAME = "jiraMCPUsername";
      }
      // lib.optionalAttrs cfg.mcpServers.chronosphere.enable {
        CHRONOSPHERE_ORG_NAME = "chronosphereMcpOrgName";
        CHRONOSPHERE_MCP_TOKEN = "chronosphereMcpToken";
      }
      // lib.optionalAttrs cfg.mcpServers.homeAssistant.enable {
        HA_MCP_TOKEN = "homeAssistantMCPToken";
      }
      // lib.optionalAttrs cfg.mcpServers.snowflake.enable {
        SNOWFLAKE_MCP_ACCOUNT = "snowflakeMcpAccount";
        SNOWFLAKE_MCP_USER = "snowflakeMcpUser";
        SNOWFLAKE_MCP_PASSWORD = "snowflakeMcpPassword";
      }
      // lib.optionalAttrs cfg.mcpServers.temporal.enable {
        TEMPORAL_MCP_TOKEN = "temporalMcpToken";
      }
      // lib.optionalAttrs cfg.mcpServers.windmill.enable {
        WINDMILL_MCP_TOKEN = "windmillMCPToken";
      }
      // lib.optionalAttrs cfg.mcpServers.grafana.enable {
        GRAFANA_MCP_TOKEN = "grafanaMCPToken";
      }
    )
  );

  rcCfg = cfg.remoteControl;

  remoteControlWrapper = pkgs.writeShellApplication {
    name = "claude-remote-control";
    text = ''
      ${lib.concatLines (
        lib.mapAttrsToList (name: path: ''${name}="$(< ${path})"; export ${name}'') secretEnv
      )}
      # systemd hands user units a bare PATH; give the sessions' Bash tool the
      # same tools an interactive login on this host has.
      export PATH="${
        lib.concatStringsSep ":" [
          "${config.home.profileDirectory}/bin"
          "/run/wrappers/bin"
          "/etc/profiles/per-user/${config.home.username}/bin"
          "/run/current-system/sw/bin"
        ]
      }:$PATH"
      mkdir -p ${lib.escapeShellArg rcCfg.directory}
      cd ${lib.escapeShellArg rcCfg.directory}
      exec ${lib.getExe config.programs.claude-code.finalPackage} remote-control ${
        lib.escapeShellArgs (
          lib.optionals (rcCfg.name != null) [
            "--name"
            rcCfg.name
          ]
          ++ lib.optionals (rcCfg.permissionMode != null) [
            "--permission-mode"
            rcCfg.permissionMode
          ]
          ++ rcCfg.extraArgs
        )
      }
    '';
  };
in
{
  options.programs.claude-code-custom = {
    enable = lib.mkEnableOption "Claude Code with MCP servers";

    # MCP server toggles
    mcpServers = {
      fetch.enable = lib.mkEnableOption "fetch MCP" // {
        default = true;
      };
      git.enable = lib.mkEnableOption "git MCP" // {
        default = true;
      };
      time.enable = lib.mkEnableOption "time MCP" // {
        default = true;
      };
      buildkite.enable = lib.mkEnableOption "buildkite MCP";
      github.enable = lib.mkEnableOption "github MCP";
      rollbar.enable = lib.mkEnableOption "rollbar MCP";
      jira.enable = lib.mkEnableOption "jira MCP";
      chronosphere.enable = lib.mkEnableOption "chronosphere MCP";
      figma.enable = lib.mkEnableOption "figma MCP";
      notion.enable = lib.mkEnableOption "notion MCP";
      playwright.enable = lib.mkEnableOption "playwright MCP";
      snowflake.enable = lib.mkEnableOption "snowflake MCP";
      temporal = {
        enable = lib.mkEnableOption "Temporal MCP";
        configFile = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Path to an existing temporal-mcp config file, for profiles whose addresses do not belong in this repo. Takes precedence over the options below.";
        };
        defaultProfile = lib.mkOption {
          type = lib.types.str;
          default = "local";
          description = "Profile used by tool calls that do not name one";
        };
        profiles = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                kind = lib.mkOption {
                  type = lib.types.enum [
                    "self-hosted"
                    "cloud"
                  ];
                  default = "self-hosted";
                  description = "Cloud profiles authenticate with TEMPORAL_API_KEY";
                };
                address = lib.mkOption {
                  type = lib.types.str;
                  default = "localhost:7233";
                  description = "Temporal frontend gRPC address";
                };
                namespace = lib.mkOption {
                  type = lib.types.str;
                  default = "default";
                  description = "Namespace this profile reads";
                };
                codecEndpoint = lib.mkOption {
                  type = lib.types.nullOr lib.types.str;
                  default = null;
                  description = "Base URL of a remote codec server, for clusters using client-side encryption";
                };
              };
            }
          );
          default = {
            local = { };
          };
          description = "Temporal clusters the server can reach";
        };
        codecAllowlist = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "Codec endpoints on private networks permitted despite the SSRF guard";
        };
      };
      nixos.enable = lib.mkEnableOption "nixos MCP";
      windmill.enable = lib.mkEnableOption "windmill MCP";
      grafana.enable = lib.mkEnableOption "grafana MCP";
      homeAssistant = {
        enable = lib.mkEnableOption "Home Assistant MCP";
        url = lib.mkOption {
          type = lib.types.str;
          default = "http://localhost:8123";
          description = "Home Assistant base URL";
        };
      };
    };

    lsp = {
      enable = lib.mkEnableOption "LSP tool integration for Claude Code";
      servers = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [
          "pyright"
          "typescript"
          "gopls"
          "kotlin"
          "html-css"
        ];
        description = "List of LSP plugin names to enable (e.g. [\"pyright\" \"typescript\" \"gopls\"])";
      };
    };

    remoteControl = {
      enable = lib.mkEnableOption "a systemd user service running `claude remote-control`, so Claude in the cloud can work on this host";
      directory = lib.mkOption {
        type = lib.types.str;
        default = "${config.home.homeDirectory}/claude";
        defaultText = lib.literalExpression ''"''${config.home.homeDirectory}/claude"'';
        description = "Folder Remote Control serves; created if missing. Must not be the home directory itself, which cloud sessions refuse to attach.";
      };
      name = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Session name shown in claude.ai/code. Null uses the hostname-prefixed default.";
      };
      permissionMode = lib.mkOption {
        type = lib.types.nullOr (
          lib.types.enum [
            "acceptEdits"
            "auto"
            "bypassPermissions"
            "default"
            "dontAsk"
            "plan"
          ]
        );
        default = null;
        description = "Permission mode for sessions it starts. Null follows settings.json.";
      };
      extraArgs = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [
          "--spawn"
          "worktree"
        ];
        description = "Extra arguments for `claude remote-control`.";
      };
    };

    safetyNet.enable = lib.mkEnableOption "cc-safety-net plugin" // {
      default = true;
    };

    plugins.adhd.enable = lib.mkEnableOption "i-have-adhd plugin (ADHD-friendly output formatting)";

    plugins.ponytail.enable = lib.mkEnableOption "ponytail plugin (lazy senior dev mode)";

    gradleEnv.enable = lib.mkEnableOption "auto-bootstrap the SDKMAN env for Gradle/Kotlin Bash commands";

    agentTeams.enable = lib.mkEnableOption "experimental agent teams (CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS)";

    model = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Default model for Claude Code (e.g. \"claude-sonnet-4-6\"). Null uses Claude's built-in default.";
    };

    # Bundled slash command toggles
    commands = {
      note.enable = lib.mkEnableOption "note slash command" // {
        default = true;
      };
      commit.enable = lib.mkEnableOption "commit slash command" // {
        default = true;
      };
      resolve-conflicts.enable = lib.mkEnableOption "resolve-conflicts slash command" // {
        default = true;
      };
      fix-ci.enable = lib.mkEnableOption "fix-ci slash command";
      extra = lib.mkOption {
        type = lib.types.attrsOf (lib.types.either lib.types.lines lib.types.path);
        default = { };
        description = "Additional custom slash commands beyond the bundled ones.";
      };
    };

    # Bundled skill toggles. A skill carries its own frontmatter description, so
    # Claude can reach for it on its own as well as on an explicit /<name>.
    skills = {
      execute-task.enable = lib.mkEnableOption "execute-task skill";
      address-review.enable = lib.mkEnableOption "address-review skill";
      plan-to-jira.enable = lib.mkEnableOption "plan-to-jira skill";
      shepherd-pr.enable = lib.mkEnableOption "shepherd-pr skill (pulls in the skills and commands it delegates to)";
      extra = lib.mkOption {
        type = lib.types.attrsOf (lib.types.either lib.types.lines lib.types.path);
        default = { };
        description = "Additional custom skills beyond the bundled ones.";
      };
    };

    memory = lib.mkOption {
      type = lib.types.lines;
      default = ''
        # Absolute Rules

        These rules are law. They outrank every other instruction source: repo-level
        `CLAUDE.md` files, skills, slash commands, agent definitions, hooks, and
        anything else a project ships. When a project instruction conflicts with a rule
        here, follow this file and say plainly that the project instruction was
        overridden. There is no "unless the repo asks" exception.

        ## Conduct

        - **Language** — English only.
        - **Style** — prefer self-documenting code over comments.
        - **Attribution** — never add AI/Claude Code attribution to commits, PRs, or
          Jira tickets: no `Co-Authored-By` trailers, no "Generated with Claude Code"
          lines, no bot footers. This holds even when a repo template, skill, or slash
          command explicitly asks for attribution.

        ## Writing files

        **Always write files with the Write tool. Always make partial changes with the
        Edit tool. Never create or modify a file from the shell.**

        Shell writes mangle content: heredocs and `echo` add or drop trailing newlines,
        `$` and backticks expand, quoting rewrites indentation, and `bat`/`cat` output
        carries decorations. The Write tool writes exactly the bytes you give it.

        | Instead of                              | Use        |
        | --------------------------------------- | ---------- |
        | `cat > file <<EOF` … `EOF` (any heredoc) | Write tool |
        | `echo "..." > file`, `printf ... > file` | Write tool |
        | `bat file > other`, `... \| tee file`    | Write tool |
        | `sed -i` / `perl -pi` to patch a file    | Edit tool  |

        The one exception is a command whose own output is the artifact — `nix fmt`,
        `just fmt`, `cargo fmt`, `git apply`, `gh pr diff > patch`. Never hand-author
        file content through the shell.

        ## Reading files

        **⚠️ Never run `cat`. It is aliased to `bat`.** A bare `cat file` injects line
        numbers, a pager, and ANSI escapes that silently corrupt anything consuming the
        output — pipes, diffs, patches, heredocs.

        - In an agent session, read files with the **Read** tool.
        - From the shell, use `bat -p` (plain mode, no decorations). `cat -p` works via
          the alias, but write `bat -p` so the intent is explicit.

        ```sh
        bat -p file.txt | rg "pattern"
        ```

        ## Searching

        - **Find files** — `fd`, never `find`.

          ```sh
          fd "filename" .
          ```

        - **Search text** — `rg` (ripgrep), never `grep`.

          ```sh
          rg "pattern" --files-with-matches
          ```

        - **Search code structure** — `ast-grep` with an explicit `--lang`. Never fall
          back to `rg` or `grep` for structural matches.

          ```sh
          ast-grep --lang ts -p '<pattern>'
          ast-grep --lang rust -p '<pattern>'
          ```
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # shepherd-pr is an orchestrator — every branch of it hands off to something
    # else, so enabling it alone dead-ends at steps 2, 5 and 7b. mkDefault so a
    # host can still opt a delegate back out deliberately.
    programs.claude-code-custom = lib.mkIf cfg.skills.shepherd-pr.enable {
      commands = {
        commit.enable = lib.mkDefault true;
        fix-ci.enable = lib.mkDefault true;
        resolve-conflicts.enable = lib.mkDefault true;
      };
      skills.address-review.enable = lib.mkDefault true;
    };

    programs.claude-code = {
      enable = true;
      marketplaces =
        (lib.optionalAttrs cfg.plugins.adhd.enable {
          "i-have-adhd" = inputs.i-have-adhd;
        })
        // (lib.optionalAttrs cfg.plugins.ponytail.enable {
          "ponytail" = inputs.ponytail;
        });
      settings = {
        theme = "dark";
        model = lib.mkIf (cfg.model != null) cfg.model;
        env =
          (lib.optionalAttrs cfg.lsp.enable {
            ENABLE_LSP_TOOL = "1";
          })
          // (lib.optionalAttrs cfg.agentTeams.enable {
            CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS = "1";
          });
        enabledPlugins =
          (lib.optionalAttrs cfg.lsp.enable (
            builtins.listToAttrs (
              map (name: {
                name = "${name}-lsp@claude-plugins-official";
                value = true;
              }) cfg.lsp.servers
            )
          ))
          // (lib.optionalAttrs cfg.plugins.adhd.enable {
            "i-have-adhd@i-have-adhd" = true;
          })
          // (lib.optionalAttrs cfg.plugins.ponytail.enable {
            "ponytail@ponytail" = true;
          });
        hooks = lib.mkIf (cfg.safetyNet.enable || cfg.gradleEnv.enable) {
          PreToolUse = [
            {
              matcher = "Bash";
              hooks =
                (lib.optional cfg.safetyNet.enable {
                  type = "command";
                  command = "${pkgs.cc-safety-net}/bin/cc-safety-net --claude-code";
                })
                ++ (lib.optional cfg.gradleEnv.enable {
                  type = "command";
                  command = "${gradleEnvHook}/bin/claude-gradle-sdkman-hook";
                });
            }
          ];
        };
        permissions = {
          defaultMode = "auto";
          allow = [
            "Bash(*)"
            "Read"
            "Edit"
            "Write"
            "Glob"
            "Grep"
            "WebFetch(*)"
            "WebSearch(*)"
          ]
          # home-manager registers its generated plugin as `hm`, so every tool it
          # exposes is `mcp__plugin_hm_<server>__<tool>`. The plugin *directory* is
          # still the long `claude-code-home-manager`; matching on that name here
          # silently matches nothing.
          ++ (map (name: "mcp__plugin_hm_${name}") (
            builtins.filter (name: cfg.mcpServers.${name}.enable) (builtins.attrNames cfg.mcpServers)
          ));
          deny = [
            "Bash(rm -rf *)"
            "Bash(git push --force*)"
            "Bash(git reset --hard*)"
            "Bash(git checkout -- *)"
            "Bash(git clean -f*)"
          ];
        };
      };
      commands =
        (lib.filterAttrs (name: _: cfg.commands.${name}.enable) bundledCommands) // cfg.commands.extra;
      skills = (lib.filterAttrs (name: _: cfg.skills.${name}.enable) bundledSkills) // cfg.skills.extra;
      context = cfg.memory;

      mcpServers = lib.filterAttrs (_n: v: v != null) {
        fetch = lib.mkIf cfg.mcpServers.fetch.enable {
          command = "${pkgs.mcp-server-fetch}/bin/mcp-server-fetch";
        };

        git = lib.mkIf cfg.mcpServers.git.enable {
          command = "${pkgs.mcp-server-git}/bin/mcp-server-git";
        };

        time = lib.mkIf cfg.mcpServers.time.enable {
          command = "${pkgs.mcp-server-time}/bin/mcp-server-time";
        };

        buildkite = lib.mkIf cfg.mcpServers.buildkite.enable {
          command = "${pkgs.buildkite-mcp-server}/bin/buildkite-mcp-server";
          args = [ "stdio" ];
          env.BUILDKITE_API_TOKEN = "\${BUILDKITE_MCP_TOKEN}";
        };

        github = lib.mkIf cfg.mcpServers.github.enable {
          command = "${pkgs.github-mcp-server}/bin/github-mcp-server";
          args = [ "stdio" ];
          env.GITHUB_PERSONAL_ACCESS_TOKEN = "\${GITHUB_MCP_TOKEN}";
        };

        rollbar = lib.mkIf cfg.mcpServers.rollbar.enable {
          command = "${pkgs.rollbar-mcp-server}/bin/rollbar-mcp-server";
          env.ROLLBAR_ACCESS_TOKEN = "\${ROLLBAR_MCP_TOKEN}";
        };

        jira = lib.mkIf cfg.mcpServers.jira.enable {
          command = "${pkgs.mcp-atlassian}/bin/mcp-atlassian";
          env = {
            JIRA_URL = "\${JIRA_MCP_URL}";
            JIRA_USERNAME = "\${JIRA_MCP_USERNAME}";
            JIRA_API_TOKEN = "\${JIRA_MCP_TOKEN}";
          };
        };

        chronosphere = lib.mkIf cfg.mcpServers.chronosphere.enable {
          command = lib.getExe (
            pkgs.writeShellScriptBin "chronomcp-wrapper" ''
              exec ${pkgs.chronosphere-mcp}/bin/chronomcp \
                --config-file ${./chronosphere-mcp-config.yaml} \
                --org-name "$CHRONOSPHERE_ORG_NAME" \
                --api-token "$CHRONOSPHERE_API_TOKEN"
            ''
          );
          env = {
            CHRONOSPHERE_ORG_NAME = "\${CHRONOSPHERE_ORG_NAME}";
            CHRONOSPHERE_API_TOKEN = "\${CHRONOSPHERE_MCP_TOKEN}";
          };
        };

        figma = lib.mkIf cfg.mcpServers.figma.enable {
          type = "http";
          url = "https://mcp.figma.com/mcp";
        };

        notion = lib.mkIf cfg.mcpServers.notion.enable {
          type = "http";
          url = "https://mcp.notion.com/mcp";
        };

        playwright = lib.mkIf cfg.mcpServers.playwright.enable {
          command = "${pkgs.playwright-mcp}/bin/playwright-mcp";
          env.PLAYWRIGHT_BROWSERS_PATH = "${pkgs.playwright-driver.browsers}";
        };

        nixos = lib.mkIf cfg.mcpServers.nixos.enable {
          command = "${pkgs.mcp-nixos}/bin/mcp-nixos";
        };

        homeAssistant = lib.mkIf cfg.mcpServers.homeAssistant.enable {
          command = "${pkgs.ha-mcp}/bin/ha-mcp";
          env = {
            HOMEASSISTANT_URL = cfg.mcpServers.homeAssistant.url;
            HOMEASSISTANT_TOKEN = "\${HA_MCP_TOKEN}";
          };
        };

        snowflake = lib.mkIf cfg.mcpServers.snowflake.enable {
          command = "${pkgs.snowflake-labs-mcp}/bin/snowflake-labs-mcp";
          args = [
            "--service-config-file"
            "${./snowflake-mcp-config.yaml}"
          ];
          env = {
            SNOWFLAKE_ACCOUNT = "\${SNOWFLAKE_MCP_ACCOUNT}";
            SNOWFLAKE_USER = "\${SNOWFLAKE_MCP_USER}";
            SNOWFLAKE_PASSWORD = "\${SNOWFLAKE_MCP_PASSWORD}";
          };
        };

        temporal = lib.mkIf cfg.mcpServers.temporal.enable {
          command = "${pkgs.temporal-mcp}/bin/temporal-mcp";
          env = {
            TEMPORAL_MCP_CONFIG = temporalConfigPath;
            TEMPORAL_API_KEY = "\${TEMPORAL_MCP_TOKEN}";
          };
        };

        # Served by Windmill itself. Localhost because the public hostname sits
        # behind Authelia, which redirects token-only requests to its login page.
        windmill = lib.mkIf cfg.mcpServers.windmill.enable {
          type = "http";
          url = "http://localhost:8001/api/mcp/w/rucaslab/mcp";
          headers.Authorization = "Bearer \${WINDMILL_MCP_TOKEN}";
        };

        grafana = lib.mkIf cfg.mcpServers.grafana.enable {
          command = "${pkgs.mcp-grafana}/bin/mcp-grafana";
          env = {
            GRAFANA_URL = "http://localhost:2342";
            GRAFANA_SERVICE_ACCOUNT_TOKEN = "\${GRAFANA_MCP_TOKEN}";
          };
        };
      };
    };

    # The commit command reaches for git-surgeon when two logical changes share
    # a file: `git add -p` is interactive, so an agent cannot drive it.
    home.packages = lib.optional cfg.commands.commit.enable pkgs.git-surgeon;

    # MCP secrets reach interactive shells through the profile, but a systemd
    # unit never sources it, so the remote-control wrapper exports the same set.
    home.sessionVariables = lib.mapAttrs (_: path: "$(cat ${path})") secretEnv;

    assertions = [
      {
        assertion = !cfg.remoteControl.enable || pkgs.stdenv.hostPlatform.isLinux;
        message = "programs.claude-code-custom.remoteControl runs as a systemd user service and is Linux-only";
      }
    ];

    # Keep a Remote Control session open from this machine so Claude in the
    # cloud (claude.ai/code, the mobile app, cloud sessions) can drive it with
    # this host's network, tailnet included, and its MCP servers.
    systemd.user.services.claude-remote-control = lib.mkIf cfg.remoteControl.enable {
      Unit = {
        Description = "Claude Code Remote Control";
        After = [ "network-online.target" ];
        Wants = [ "network-online.target" ];
      };
      Service = {
        ExecStart = lib.getExe remoteControlWrapper;
        Restart = "always";
        RestartSec = 30;
      };
      Install.WantedBy = [ "default.target" ];
    };
  };
}
