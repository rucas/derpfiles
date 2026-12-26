# NOTE: https://www.fbrs.io/nix-overlays/
{ inputs, ... }:
_final: prev: {
  # NOTE: added to stop cache miss for direnv build
  direnv = prev.direnv.overrideAttrs { doCheck = false; };
  mcp-nixos = prev.mcp-nixos.overrideAttrs (old: {
    # test_store.py scans the real /nix/store and is flaky in the sandbox
    # (e.g. store filenames containing "Error" trip its assertions).
    disabledTestPaths = (old.disabledTestPaths or [ ]) ++ [ "tests/test_store.py" ];
  });
  ha-mcp = prev.ha-mcp.overridePythonAttrs (old: {
    disabledTestPaths =
      (old.disabledTestPaths or [ ])
      ++ [
        # Upstream expectation omits the darwin-only "macOS may block local
        # network access" hint the code appends, so it fails only on darwin.
        "tests/src/unit/test_tool_error_signaling.py::TestClassifiedGuidanceSurvivesCallerSuggestions::test_environment_guidance_comes_first"
      ]
      # Expects json.loads on 200k-deep nesting to hit RecursionError; Python
      # 3.14's stack-based recursion guard lets it parse on the Linux builder.
      ++ prev.lib.optionals prev.stdenv.hostPlatform.isLinux [
        "tests/src/unit/test_tool_dispatch.py::test_deeply_nested_arguments_string_is_a_malformed_envelope_not_a_crash"
      ]
      # Busy-port detection: macOS lets the second bind succeed (SO_REUSEADDR
      # semantics differ from Linux), so these asserts fail on darwin builders.
      ++ prev.lib.optionals prev.stdenv.hostPlatform.isDarwin [
        "tests/src/unit/test_embedded_listen.py::test_busy_port_reads_as_a_startup_exit"
        "tests/src/unit/test_listen_sockets.py::test_port_in_use_is_reported_not_skipped"
        "tests/src/unit/test_listen_sockets.py::test_port_held_on_ipv6_only_keeps_the_ipv4_listener"
      ];
  });
  # dotnet-sdk is only a check input (and a DOTNET_ROOT env ref), but darwin's
  # source-built dotnet is not in the binary cache and takes hours to build.
  pre-commit = prev.pre-commit.overridePythonAttrs (old: {
    doCheck = false;
    dontUsePytestCheck = true;
    env = builtins.removeAttrs old.env [ "DOTNET_ROOT" ];
  });
  claude-code = prev.callPackage ../pkgs/claude-code { };
  yabai = prev.callPackage ../pkgs/yabai { };
  buildkite-mcp-server = prev.callPackage ../pkgs/buildkite-mcp-server { };
  rollbar-mcp-server = prev.callPackage ../pkgs/rollbar-mcp-server { };
  mcp-atlassian = prev.callPackage ../pkgs/mcp-atlassian { };
  ledger-sync = prev.callPackage ../pkgs/ledger-sync { };
  git-wt = prev.callPackage ../pkgs/git-wt { };
  git-surgeon = prev.callPackage ../pkgs/git-surgeon { };
  windmill-sync = prev.callPackage ../pkgs/windmill-sync { };
  actual-budget-api = prev.callPackage ../pkgs/actual-budget-api { };
  windmill = prev.windmill.overrideAttrs (old: {
    patches = map (
      p:
      if builtins.baseNameOf (toString p) == "python_versions.patch" then
        ../pkgs/windmill-patches/python_versions.patch
      else
        p
    ) old.patches;
  });
  ledger-watch = prev.callPackage ../pkgs/ledger-watch {
    fswatch = if prev.stdenv.hostPlatform.isDarwin then prev.fswatch else null;
    inotify-tools = if prev.stdenv.hostPlatform.isLinux then prev.inotify-tools else null;
  };
  snowflake-labs-mcp = prev.callPackage ../pkgs/snowflake-labs-mcp { };
  chronosphere-mcp = prev.callPackage ../pkgs/chronosphere-mcp { };
  chronoctl = prev.callPackage ../pkgs/chronoctl { };
  crw = prev.callPackage ../pkgs/crw { };
  donetick = prev.callPackage ../pkgs/donetick { };
  ytzero = prev.callPackage ../pkgs/ytzero { };
  temporal-mcp = prev.callPackage ../pkgs/temporal-mcp { src = inputs.temporal-mcp; };

  gcal = prev.gcal.overrideAttrs (oldAttrs: rec {
    version = "4.2.0";

    src = prev.fetchurl {
      url = "https://www.alteholz.dev/gnu/gcal-${version}.tar.xz";
      hash = "sha256-2L0tdBHnglHWcGSqDxymClI7+FbuPm2J0H2FoSM0eNw=";
    };

    patches = [ ];

    nativeBuildInputs = (oldAttrs.nativeBuildInputs or [ ]) ++ [ prev.pkg-config ];
    buildInputs = (oldAttrs.buildInputs or [ ]) ++ [ prev.check ];

    postPatch = ''
      sed -i '/^SUBDIRS/,/^$/{ /tests/d; }' Makefile.in
    '';

    doCheck = false;
  });

  pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
    (_python-final: python-prev: {
      mcp = python-prev.mcp.overridePythonAttrs (_old: {
        postPatch = "";
        doCheck = false;
      });
      fastmcp = python-prev.fastmcp.overridePythonAttrs (_old: {
        doCheck = false;
      });
      posthog = python-prev.posthog.overridePythonAttrs (_old: {
        # The suite assumes a fast, idle machine: test_contexts.py forks a
        # multi-threaded process (ENOMEM on CI), and test_client.py asserts
        # exact background-consumer batch counts after a 1s sleep.
        doCheck = false;
      });
    })
  ];

  gitui = prev.rustPlatform.buildRustPackage {
    pname = "gitui";
    version = "unstable";

    src = inputs.gitui;

    cargoLock = {
      lockFile = "${inputs.gitui}/Cargo.lock";
    };

    OPENSSL_NO_VENDOR = "1";

    # cargoSetupHook's cargoUseSystemLibs (a preConfigure hook) exports
    # LIBGIT2_NO_VENDOR=1, clobbering any derivation attr. libgit2-sys pins
    # libgit2 1.9.x with the `experimental` (sha256) feature, which nixpkgs'
    # libgit2 doesn't provide — re-enable the vendored copy after that hook.
    preBuild = ''
      export LIBGIT2_NO_VENDOR=0
    '';

    nativeBuildInputs = with prev; [
      pkg-config
      cmake
      perl
      git
    ];

    buildInputs =
      with prev;
      [
        openssl
        zlib
      ]
      ++ prev.lib.optionals prev.stdenv.hostPlatform.isDarwin [
        libiconv
      ];

    doCheck = false;

    inherit (prev.gitui) meta;
  };
  cc-safety-net = prev.stdenv.mkDerivation {
    pname = "cc-safety-net";
    version = "unstable";
    src = inputs.claude-code-safety-net;
    nativeBuildInputs = [ prev.makeWrapper ];
    installPhase = ''
      runHook preInstall
      mkdir -p $out/lib/cc-safety-net
      cp -r dist $out/lib/cc-safety-net/
      mkdir -p $out/bin
      makeWrapper ${prev.nodejs}/bin/node $out/bin/cc-safety-net \
        --add-flags "$out/lib/cc-safety-net/dist/bin/cc-safety-net.js"
      runHook postInstall
    '';
    meta.mainProgram = "cc-safety-net";
  };
  tmuxPlugins = prev.tmuxPlugins // {
    tmux-1password = prev.tmuxPlugins.mkTmuxPlugin {
      pluginName = "tmux-1password";
      version = "unstable-2024-01-30";
      src = inputs.tmux-1password;
      rtpFilePath = "plugin.tmux";
    };
    tmux-pomodoro-plus = prev.tmuxPlugins.mkTmuxPlugin {
      pluginName = "tmux-pomodoro-plus";
      version = "unstable-2025-10-15";
      src = inputs.tmux-pomodoro-plus;
      rtpFilePath = "pomodoro.tmux";
    };
    # shadows nixpkgs' tmux-which-key, which is the unrelated alexwforsythe plugin
    tmux-which-key = prev.tmuxPlugins.mkTmuxPlugin {
      pluginName = "tmux-which-key";
      version = "unstable-2026-08-25";
      src = inputs.tmux-which-key;
      rtpFilePath = "which-key.tmux";
    };
  };
  home-assistant-custom-lovelace-modules = prev.home-assistant-custom-lovelace-modules // {
    lovelace-layout-card = prev.callPackage ../pkgs/lovelace-layout-card { };
    bubble-card = prev.callPackage ../pkgs/bubble-card { };
  };
  home-assistant-themes = {
    graphite = prev.callPackage ../pkgs/graphite { };
  };
}
