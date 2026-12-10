{
  lib,
  stdenvNoCC,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  ripgrep,
  versionCheckHook,
}:
let
  sources = lib.importJSON ./sources.json;
in
stdenvNoCC.mkDerivation {
  pname = "antigravity-cli";
  # version・取得URL・hashは sources.json（upstreamの manifest.json から attos-ci update-packages が書く）。
  inherit (sources) version;

  src = fetchurl (
    sources.platforms.${stdenvNoCC.hostPlatform.system}
      or (throw "antigravity-cli: unsupported system ${stdenvNoCC.hostPlatform.system}")
  );
  sourceRoot = ".";

  # glibc版の単一Go binary（依存はglibcだけ）。autoPatchelfでinterpreterとglibcのrpathを入れ、nix-ldは使わない。
  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  dontConfigure = true;
  dontBuild = true;

  # AGY_CLI_DISABLE_AUTO_UPDATE=true（`true` 以外の値は無視される）: 起動のたびのbackground自己更新を止める。
  # 明示の `agy update` はこの変数を見ないが、store pathが書き込めないため置き換えずにerrorで終わる。
  # ANTIGRAVITY_DISABLE_EMBEDDED_RIPGREP: 同梱ripgrepを実行時に展開・実行させず、PATHのnixpkgs ripgrepを使わせる。
  installPhase = ''
    runHook preInstall
    install -Dm755 antigravity "$out/libexec/antigravity-cli/agy"
    makeWrapper "$out/libexec/antigravity-cli/agy" "$out/bin/agy" \
      --set AGY_CLI_DISABLE_AUTO_UPDATE true \
      --set-default ANTIGRAVITY_DISABLE_EMBEDDED_RIPGREP true \
      --suffix PATH : ${lib.makeBinPath [ ripgrep ]}
    runHook postInstall
  '';

  nativeInstallCheckInputs = [ versionCheckHook ];
  doInstallCheck = true;
  preInstallCheck = ''
    export HOME="$TMPDIR"
  '';

  meta = {
    description = "Google Antigravity CLI (agy), terminal agent client";
    homepage = "https://antigravity.google/docs/cli/reference/";
    changelog = "https://antigravity.google/changelog";
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = lib.attrNames sources.platforms;
    mainProgram = "agy";
  };
}
