{
  lib,
  buildGoLatestModule,
  fetchFromGitHub,
}:

# Upstream's go.mod tracks the newest Go release, ahead of nixpkgs' default.
buildGoLatestModule (finalAttrs: {
  pname = "buildkite-mcp-server";
  version = "1.45.0";

  src = fetchFromGitHub {
    owner = "buildkite";
    repo = "buildkite-mcp-server";
    tag = "v${finalAttrs.version}";
    hash = "sha256-mIO4GcTmHk4U5w+8AMt2vuBElRS/TOPBJoPdBevjsH4=";
  };

  vendorHash = "sha256-o3dpNc/kZdfp1oVT3gt6k5QDJ2xktnugHtaDeR1P2nA=";

  subPackages = [ "cmd/buildkite-mcp-server" ];

  ldflags = [
    "-s"
    "-w"
  ];

  meta = {
    description = "Model Context Protocol server for Buildkite CI/CD";
    homepage = "https://github.com/buildkite/buildkite-mcp-server";
    license = lib.licenses.mit;
    maintainers = [ ];
    mainProgram = "buildkite-mcp-server";
  };
})
