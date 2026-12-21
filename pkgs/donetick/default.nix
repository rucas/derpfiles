{
  lib,
  stdenvNoCC,
  fetchurl,
}:

# Chore and task tracker, installed from the upstream release archive rather
# than built from source: the web frontend lives in a second repo
# (donetick/frontend) and is embedded during the release build, while the
# frontend/dist committed in the source tree is a placeholder that serves a
# blank page. The binary is pure-Go and statically linked, so it needs no
# patching.
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "donetick";
  version = "0.1.91";

  src = fetchurl {
    url = "https://github.com/donetick/donetick/releases/download/v${finalAttrs.version}/donetick_Linux_x86_64.tar.gz";
    hash = "sha256-HilLD1V1HUezZYPvEO/YeLjrrBiJkyvyHQUcPkv8uGI=";
  };

  # The archive holds ./donetick beside a ./config directory, with no top level.
  sourceRoot = ".";

  installPhase = ''
    runHook preInstall
    install -Dm755 donetick $out/bin/donetick
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    # Guards the reason this is a binary install: a source build (or an upstream
    # release built without the frontend) embeds the placeholder page instead.
    grep -qa 'dist/assets/index-' $out/bin/donetick
    ! grep -qa 'replaced by the frontend build process' $out/bin/donetick
    runHook postInstallCheck
  '';

  meta = {
    description = "Self-hosted chore and task tracker";
    homepage = "https://github.com/donetick/donetick";
    license = lib.licenses.agpl3Only;
    maintainers = [ ];
    mainProgram = "donetick";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
