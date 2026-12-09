# nixpkgs dropped floorp-bin (NixOS/nixpkgs aed80336, no maintainer); this is its x86_64-linux
# recipe, fed with the upstream release tarball. modules/floorp wraps it with the host's wrapFirefox.
{
  lib,
  stdenv,
  fetchurl,
  wrapGAppsHook3,
  autoPatchelfHook,
  alsa-lib,
  curl,
  dbus-glib,
  gtk3,
  libxtst,
  libva,
  pciutils,
  pipewire,
  adwaita-icon-theme,
  patchelfUnstable, # --no-clobber-old-sections
  writeText,
}:

let
  policiesJson = writeText "floorp-policies.json" (
    builtins.toJSON { policies.DisableAppUpdate = true; }
  );
in
stdenv.mkDerivation (finalAttrs: {
  pname = "floorp-bin-unwrapped";
  version = "12.21.5";

  src = fetchurl {
    url = "https://github.com/Floorp-Projects/Floorp/releases/download/v${finalAttrs.version}/floorp-linux-x86_64.tar.xz";
    hash = "sha256-sUENdhLkckAuVxjwSuTkrG6LZnUo1fAOVL0Ja1G1ldg=";
  };

  nativeBuildInputs = [
    wrapGAppsHook3
    autoPatchelfHook
    patchelfUnstable
  ];

  buildInputs = [
    gtk3
    adwaita-icon-theme
    alsa-lib
    dbus-glib
    libxtst
  ];

  runtimeDependencies = [
    curl
    pciutils
    libva.out
  ];

  appendRunpaths = [ "${pipewire}/lib" ];

  # Firefox processes relocations itself from a fixed offset ("relrhack").
  patchelfFlags = [ "--no-clobber-old-sections" ];

  installPhase = ''
    runHook preInstall
    # Updates come from Nix; the updater is disabled by policy.
    rm -v updater icons/updater.png updater.ini update-settings.ini
    mkdir -p "$out/lib" "$out/bin"
    cp -r . "$out/lib/floorp-bin-${finalAttrs.version}"
    ln -s "$out/lib/floorp-bin-${finalAttrs.version}/floorp" "$out/bin/floorp"
    mkdir -p "$out/lib/floorp-bin-${finalAttrs.version}/distribution"
    ln -s ${policiesJson} "$out/lib/floorp-bin-${finalAttrs.version}/distribution/policies.json"
    runHook postInstall
  '';

  # Attributes wrapFirefox reads from the browser.
  passthru = {
    binaryName = "floorp";
    applicationName = "Floorp";
    libName = "floorp-bin-${finalAttrs.version}";
    withFFmpeg = true;
    withGSSAPI = true;
    inherit gtk3;
  };

  meta = {
    changelog = "https://blog.floorp.app/en/release/${finalAttrs.version}/";
    description = "Fork of Firefox that seeks balance between versatility, privacy and web openness";
    homepage = "https://floorp.app/";
    license = with lib.licenses; [
      mpl20
      mit
    ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "floorp";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
