{
  description = "The original derpfiles flake";

  inputs = {
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixpkgs = {
      url = "github:nixos/nixpkgs/nixpkgs-unstable";
    };
    nix-darwin = {
      url = "github:LnL7/nix-darwin";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    alacritty-theme = {
      url = "github:alexghr/alacritty-theme.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    tmux-1password = {
      url = "github:yardnsm/tmux-1password";
      flake = false;
    };
    spacebar = {
      # Pins its own nixpkgs: the build references darwin.apple_sdk_11_0,
      # removed from nixpkgs-unstable, so it cannot follow root.
      url = "github:cmacrae/spacebar";
    };
    fast-syntax-highlighting = {
      url = "github:zdharma-continuum/fast-syntax-highlighting";
      flake = false;
    };
    firefox-addons = {
      url = "gitlab:rycee/nur-expressions?dir=pkgs/firefox-addons";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nur = {
      url = "github:nix-community/nur";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    betterfox-nix = {
      url = "github:HeitorAugustoLN/betterfox-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    english-words = {
      url = "github:dwyl/english-words";
      flake = false;
    };
    git-alias = {
      url = "github:GitAlias/gitalias";
      flake = false;
    };
    kube-aliases = {
      url = "github:Dbz/kube-aliases";
      flake = false;
    };
    nxvm = {
      # Pins its own nixpkgs on purpose: following root re-derives the nixvim
      # closure, so the binaries nxvm pushed to nxvm.cachix.org never match and
      # every host rebuilds neovim -> marksman -> dotnet from source.
      url = "github:rucas/nxvm";
    };
    tmux-pomodoro-plus = {
      url = "github:olimorris/tmux-pomodoro-plus";
      flake = false;
    };
    tmux-which-key = {
      url = "github:nucc/tmux-which-key";
      flake = false;
    };
    opnix = {
      url = "github:brizzbuzz/opnix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    gitui = {
      url = "github:gitui-org/gitui";
      flake = false;
    };
    claude-code-safety-net = {
      url = "github:kenryu42/claude-code-safety-net";
      flake = false;
    };
    temporal-mcp = {
      url = "github:rucas/temporal-mcp/worktree-codec-endpoint-support";
      flake = false;
    };
    i-have-adhd = {
      url = "github:ayghri/i-have-adhd";
      flake = false;
    };
    ponytail = {
      url = "github:DietrichGebert/ponytail";
      flake = false;
    };
    rucaslab = {
      url = "github:rucas/rucaslab";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    pre-commit-hooks = {
      url = "github:cachix/pre-commit-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{
      self,
      nixpkgs,
      flake-parts,
      pre-commit-hooks,
      ...
    }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [
        ./flake-modules/hosts.nix
        inputs.treefmt-nix.flakeModule
      ];

      systems = [
        "aarch64-darwin"
        "x86_64-linux"
      ];

      perSystem =
        {
          config,
          system,
          self',
          ...
        }:
        let
          pkgs = import nixpkgs {
            localSystem.system = system;
            config.allowUnfree = true;
            overlays = [ self.overlays.default ];
          };
          inherit (pkgs.stdenv.hostPlatform) isDarwin;
        in
        {
          _module.args.pkgs = pkgs;

          treefmt = {
            projectRootFile = "flake.nix";
            programs = {
              nixfmt.enable = true;
              prettier.enable = true;
              shfmt = {
                enable = true;
                # treefmt-nix stopped defaulting to `-i 2` (null now means tabs).
                indent_size = 2;
              };
              taplo.enable = true;
            };
            # Leave hand-maintained prose docs alone; format data/config only.
            settings.formatter.prettier.excludes = [ "*.md" ];
            # git-crypt-encrypted files are opaque blobs when locked; never format them.
            settings.global.excludes = [ "secrets/**" ];
          };

          checks = {
            pre-commit-check = pre-commit-hooks.lib.${system}.run {
              # pre-commit-hooks.nix builds from its own un-overlaid nixpkgs, so
              # without this the overlay's dotnet-free pre-commit is bypassed.
              package = pkgs.pre-commit;
              src = builtins.path {
                path = ./.;
                name = "source";
              };
              hooks = {
                statix = {
                  enable = true;
                  settings.ignore = [ ".direnv" ];
                };
                deadnix.enable = true;
                treefmt = {
                  enable = true;
                  package = config.treefmt.build.wrapper;
                };
              };
            };

            # A hand-pinned package must either be auto-updated or carry a
            # written reason for staying manual.
            update-coverage =
              let
                manifest = pkgs.lib.importJSON ./.github/nix-update.json;
                covered = (map (p: p.attr) manifest.packages) ++ builtins.attrNames manifest.skip;
                uncovered = pkgs.lib.subtractLists covered (builtins.attrNames self'.packages);
              in
              if uncovered == [ ] then
                pkgs.emptyFile
              else
                throw "add to `packages` or `skip` in .github/nix-update.json: ${pkgs.lib.concatStringsSep ", " uncovered}";
          };

          devShells.default = pkgs.mkShell {
            inherit (self'.checks.pre-commit-check) shellHook;
            packages = [
              pkgs.jq
              pkgs.just
              pkgs.nixd
              pkgs.statix
              pkgs.deadnix
              pkgs.nix-update
            ];
          };

          # Every hand-pinned package is exposed here so `nix-update --flake`
          # can address it; see .github/nix-update.json.
          packages = {
            inherit (pkgs)
              actual-budget-api
              buildkite-mcp-server
              cc-safety-net
              chronoctl
              chronosphere-mcp
              claude-code
              git-surgeon
              git-wt
              gitui
              ledger-sync
              ledger-watch
              rollbar-mcp-server
              snowflake-labs-mcp
              temporal-mcp
              windmill-sync
              ;
            inherit (pkgs.home-assistant-custom-lovelace-modules) bubble-card lovelace-layout-card;
            inherit (pkgs.home-assistant-themes) graphite;
            inherit (pkgs.tmuxPlugins) tmux-1password tmux-pomodoro-plus tmux-which-key;

            # Called inline by nixos/home-assistant, so not overlay attributes.
            lovelace-auto-entities = pkgs.callPackage ./pkgs/lovelace-auto-entities { };
            my-cards = pkgs.callPackage ./pkgs/my-cards { };
          }
          // pkgs.lib.optionalAttrs isDarwin {
            # mcp-atlassian vendors macosx_11_0_arm64 wheels.
            inherit (pkgs) mcp-atlassian yabai;
          }
          // pkgs.lib.optionalAttrs (!isDarwin) {
            inherit (pkgs) crw donetick ytzero;
            # Home Assistant component, called inline by nixos/home-assistant;
            # home-assistant is Linux-only.
            lock-code-manager = pkgs.callPackage ./pkgs/lock-code-manager { };
          };
        };

      # Declarative host configurations
      hosts = {
        blkmrkt = {
          username = "lucas";
          arch = "aarch64-darwin";
          env = "darwin";
        };
        lronden-m-vy79p = {
          username = "lucas.rondenet";
          arch = "aarch64-darwin";
          env = "darwin";
        };
        salus = {
          username = "lucas";
          arch = "aarch64-darwin";
          env = "darwin";
        };
        rucaslab = {
          username = "lucas";
          arch = "x86_64-linux";
          env = "nixos";
        };
      };

      flake = {
        overlays.default = import ./overlays/default.nix { inherit self inputs; };
      };
    };
}
