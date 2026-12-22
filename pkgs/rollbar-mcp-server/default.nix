{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
}:

buildNpmPackage rec {
  pname = "rollbar-mcp-server";
  version = "0.10.0";

  src = fetchFromGitHub {
    owner = "rollbar";
    repo = "rollbar-mcp-server";
    rev = "v${version}";
    hash = "sha256-w4bHyCrsp3g8IZHzAin37z4PK1LUoDJ9dwgWLS3nB9I=";
  };

  npmDepsHash = "sha256-yKMcpafXEKSMdY0noiT3lhTwQ+tJHACal5+GAjqJID4=";

  meta = {
    description = "Model Context Protocol server for Rollbar error monitoring";
    homepage = "https://github.com/rollbar/rollbar-mcp-server";
    license = lib.licenses.mit;
    maintainers = [ ];
    platforms = lib.platforms.all;
    mainProgram = "rollbar-mcp-server";
  };
}
