{
  lib,
  stdenvNoCC,
  fetchurl,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "attotube";
  version = "0.1.1";

  src = fetchurl {
    url = "https://git.attodao.cc/AttODao/AttOTube/releases/download/v${finalAttrs.version}/attotube-${finalAttrs.version}-x86_64-linux-musl.tar.gz";
    hash = "sha256-edEmY0K0w/x7irIxnxWDYmKVbtQRC7JCrM+LC+hCuHg=";
  };

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 bin/attotube "$out/bin/attotube"
    mkdir -p "$out/share/attotube"
    cp -r share/attotube/ui "$out/share/attotube/ui"
    install -Dm644 share/attotube/extension/*.zip -t "$out/share/attotube/extension"
    install -Dm644 LICENSE README.md -t "$out/share/doc/attotube"
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/bin/attotube" --help | grep -q check-config
    test -f "$out/share/attotube/ui/index.html"
    test -f "$out/share/attotube/extension/attotube-extension-${finalAttrs.version}.zip"
    runHook postInstallCheck
  '';

  meta = {
    description = "Video downloader for YouTube, niconico and Twitch with subscriptions and a web UI (static server, web UI and Firefox extension zip)";
    homepage = "https://git.attodao.cc/AttODao/AttOTube";
    license = lib.licenses.gpl3Plus;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "attotube";
  };
})
