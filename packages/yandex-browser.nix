{ pkgs }:
let
  # Reuse Chromium's library set from our pinned Nixpkgs, including dlopen deps.
  chrome = pkgs.google-chrome;
in
pkgs.stdenvNoCC.mkDerivation {
  pname = "yandex-browser";
  version = "26.10.0.1860";
  src = pkgs.fetchurl {
    url = "https://repo.yandex.ru/yandex-browser/deb/pool/main/y/yandex-browser-stable/yandex-browser-stable_26.10.0.1860-1_amd64.deb";
    hash = "sha256-hHm5ohlUoSPlwtmw9KiM1dp/0+OZ/ebr7T5iiI1oeMI=";
  };
  nativeBuildInputs = [
    pkgs.makeWrapper
    pkgs.patchelf
  ];
  inherit (chrome) buildInputs;
  dontStrip = true;
  unpackPhase = ''
    ${pkgs.binutils}/bin/ar x "$src"
    tar xf data.tar.xz
  '';
  installPhase = ''
    runHook preInstall
    mkdir -p "$out/lib" "$out/bin" "$out/share"
    cp -a opt/yandex/browser "$out/lib/yandex-browser"
    cp -a usr/share/icons "$out/share/"
    for elf in "$out/lib/yandex-browser"/*; do
      if ${pkgs.patchelf}/bin/patchelf --print-interpreter "$elf" >/dev/null 2>&1; then
        ${pkgs.patchelf}/bin/patchelf --set-interpreter ${pkgs.stdenv.cc.bintools.dynamicLinker} \
          --set-rpath '${chrome.rpath}:$ORIGIN' "$elf"
      fi
    done
    makeWrapper "$out/lib/yandex-browser/yandex_browser" "$out/bin/yandex-browser-unwrapped" \
      --prefix LD_LIBRARY_PATH : "${chrome.rpath}:$out/lib/yandex-browser" \
      --prefix XDG_DATA_DIRS : "$XDG_ICON_DIRS:$GSETTINGS_SCHEMAS_PATH:/run/opengl-driver/share"
    runHook postInstall
  '';
  meta = {
    description = "Yandex Browser stable";
    homepage = "https://browser.yandex.ru/";
    license = pkgs.lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ pkgs.lib.sourceTypes.binaryNativeCode ];
  };
}
