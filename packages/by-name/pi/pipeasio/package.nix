{
  cmake,
  coreutils,
  fetchFromGitHub,
  findutils,
  lib,
  libarchive,
  makeWrapper,
  ninja,
  pkgs,
  pipewire,
  pkg-config,
  qt6,
  stdenv,
  wineWow64Packages,
  yaml-cpp,
  zlib,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "pipeasio";
  version = "1.10.1";

  src = fetchFromGitHub {
    owner = "M0n7y5";
    repo = "pipeasio";
    tag = "v${finalAttrs.version}";
    hash = "sha256-d6vfHoScOEZxYbBUw+7XNeFm8lKX9FCY14nBxuE41jk=";
  };

  nativeBuildInputs = [
    cmake
    makeWrapper
    ninja
    pkgs.pkgsCross.mingw-msvcrt-x86_64.stdenv.cc
    pkg-config
    qt6.wrapQtAppsHook
    wineWow64Packages.stable
  ];

  buildInputs = [
    qt6.qtbase
    pipewire
    libarchive
    yaml-cpp
    zlib
  ];

  dontWrapQtApps = true;

  cmakeFlags = [
    "-DBUILD_SETTINGS_PANEL=ON"
    "-DBUILD_TESTS=OFF"
    "-DBUILD_ARM64=OFF"
    "-DWINE_INCLUDE_DIRS=${
      lib.concatStringsSep ";" [
        "${wineWow64Packages.stable}/include"
        "${wineWow64Packages.stable}/include/wine"
        "${wineWow64Packages.stable}/include/wine/windows"
      ]
    }"
  ];

  postPatch = ''
    patchShebangs pipeasio-register
  '';

  postFixup = ''
    wrapQtApp $out/bin/pipeasio-settings
    wrapQtApp $out/bin/pipeasio-manage

    wrapProgram $out/bin/pipeasio-register \
      --prefix PATH : ${
        lib.makeBinPath [
          coreutils
          findutils
          wineWow64Packages.stable
        ]
      } \
      --set PIPEASIO_PREFIX $out
  '';

  meta = {
    homepage = "https://github.com/M0n7y5/pipeasio";
    description = "ASIO to PipeWire driver for Wine and Proton";
    license = lib.licenses.gpl3Plus;
    platforms = [ "x86_64-linux" ];
    mainProgram = "pipeasio-register";
  };
})
