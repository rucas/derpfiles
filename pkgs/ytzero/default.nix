{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
  bun,
  deno,
  ffmpeg-headless,
  yt-dlp,
}:

# Self-hosted YouTube front end. The release archive holds the server's
# TypeScript, which Bun runs directly, and the prebuilt web UI; only the
# server's npm dependencies have to be fetched separately.
stdenv.mkDerivation (finalAttrs: {
  pname = "ytzero";
  version = "2026.12.13";

  src = fetchurl {
    url = "https://github.com/Pelski/ytzero/releases/download/${finalAttrs.version}/ytzero-${finalAttrs.version}.tar.gz";
    hash = "sha256-4b/+/TP5AoEjqu9U2kiUCIi5iPqOryERIBeIAL5+1SI=";
  };

  patches = [
    # Upstream cannot initialise an empty postgres database: its image cache
    # creates a table before the emptiness check runs, and its schema translation
    # rejects composite foreign keys. Drop this once a release fixes both.
    ./postgres-bootstrap.patch
    # When YouTube refuses the page scrape, upstream only retries through yt-dlp
    # if cookies are uploaded. Without the retry the video cannot be imported,
    # so it plays in the YouTube embed and never downloads.
    ./anonymous-metadata-retry.patch
  ];
  # The archive has no leading app/ directory.
  patchFlags = [ "-p2" ];

  nodeModules = stdenvNoCC.mkDerivation {
    pname = "ytzero-node-modules";
    inherit (finalAttrs) version src;

    nativeBuildInputs = [ bun ];

    dontConfigure = true;
    buildPhase = ''
      runHook preBuild
      export HOME=$TMPDIR
      bun install --production --frozen-lockfile --ignore-scripts --backend=copyfile
      rm -r node_modules/@img/*musl* node_modules/@resvg/*musl*
      runHook postBuild
    '';
    installPhase = ''
      runHook preInstall
      cp -r node_modules $out
      runHook postInstall
    '';
    # A fixed-output derivation must not reference the store.
    dontFixup = true;

    outputHashMode = "recursive";
    outputHash = "sha256-X7AJvddcCi6nXIVRmIhzG8BJahFzaXS9dJ6GsFhgh/w=";
  };

  nativeBuildInputs = [ makeWrapper ];

  dontBuild = true;
  # sharp's prebuilt libvips segfaults once patchelf has rewritten it, so the
  # native modules stay untouched and find libstdc++ through the wrapper.
  dontStrip = true;
  dontPatchELF = true;

  # The server imports ../../shared, so this mirrors the repository layout.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/ytzero/app
    cp -r shared $out/share/ytzero/
    cp -r src public package.json $out/share/ytzero/app/
    cp -r ${finalAttrs.nodeModules} $out/share/ytzero/app/node_modules
    chmod -R u+w $out/share/ytzero/app/node_modules
    makeWrapper ${lib.getExe bun} $out/bin/ytzero \
      --chdir $out/share/ytzero/app \
      --set YTZERO_VERSION ${finalAttrs.version} \
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ stdenv.cc.cc ]} \
      --prefix PATH : ${
        lib.makeBinPath [
          deno
          ffmpeg-headless
          yt-dlp
        ]
      } \
      --add-flags src/index.ts
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    # The native modules only fail once something loads them.
    (cd $out/share/ytzero/app && LD_LIBRARY_PATH=${lib.makeLibraryPath [ stdenv.cc.cc ]} \
      ${lib.getExe bun} -e 'await import("sharp"); await import("@resvg/resvg-js")')
    runHook postInstallCheck
  '';

  meta = {
    description = "Self-hosted YouTube front end with ad-free playback";
    homepage = "https://github.com/Pelski/ytzero";
    license = lib.licenses.unlicense;
    maintainers = [ ];
    mainProgram = "ytzero";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [
      lib.sourceTypes.fromSource
      lib.sourceTypes.binaryNativeCode
    ];
  };
})
