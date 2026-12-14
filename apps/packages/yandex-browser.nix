{ pkgs }:
let
  # Reuse Chromium's library set from our pinned Nixpkgs, including dlopen deps.
  chrome = pkgs.google-chrome;
  # Match Chromium 154 in this Yandex release using Yandex's codecs_snap.json.
  codecs = pkgs.fetchurl {
    url = "https://api.snapcraft.io/api/v1/snaps/download/XXzVIXswXKHqlUATPqGCj2w2l7BxosS8_123.snap";
    hash = "sha256-53lnmfTmyZiCpUUkiCkRhtSal00ZfBeRqqFx82roQHU=";
  };
  gst = pkgs.gst_all_1;
  gstPlugins = with gst; [
    gst-plugins-base
    gst-plugins-good
    gst-plugins-bad
    gst-plugins-ugly
    gst-libav
  ];
  rpath = "${chrome.rpath}:${pkgs.lib.makeLibraryPath ([ gst.gstreamer ] ++ gstPlugins)}";
in
pkgs.stdenvNoCC.mkDerivation {
  pname = "yandex-browser";
  version = "26.11.1.1112";
  src = pkgs.fetchurl {
    url = "https://repo.yandex.ru/yandex-browser/deb/pool/main/y/yandex-browser-stable/yandex-browser-stable_26.11.1.1112-1_amd64.deb";
    hash = "sha256-7lbuNDxJqzNxl94jQ/99YBIZ15u96TDPjbXYkHEE7GI=";
  };
  nativeBuildInputs = [
    pkgs.makeWrapper
    pkgs.patchelf
    pkgs.squashfsTools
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
    unsquashfs -cat ${codecs} chromium-ffmpeg-git-2026-08-25/chromium-ffmpeg/libffmpeg.so \
      > "$out/lib/yandex-browser/libffmpeg.so"
    chmod u+w "$out/lib/yandex-browser/libffmpeg.so"
    patchelf --set-rpath '${rpath}:$ORIGIN' "$out/lib/yandex-browser/libffmpeg.so"
    ln -s ${pkgs.widevine-cdm}/share/google/chrome/WidevineCdm "$out/lib/yandex-browser/WidevineCdm"
    for elf in "$out/lib/yandex-browser"/*; do
      if ${pkgs.patchelf}/bin/patchelf --print-interpreter "$elf" >/dev/null 2>&1; then
        ${pkgs.patchelf}/bin/patchelf --set-interpreter ${pkgs.stdenv.cc.bintools.dynamicLinker} \
          --set-rpath '${rpath}:$ORIGIN' "$elf"
      fi
    done
    makeWrapper "$out/lib/yandex-browser/yandex_browser" "$out/bin/yandex-browser-unwrapped" \
      --prefix LD_LIBRARY_PATH : "${rpath}:$out/lib/yandex-browser" \
      --set FOUND_FFMPEG 1 \
      --set THE_BEST_FFMPEG_LIBRARY "$out/lib/yandex-browser/libffmpeg.so" \
      --set GST_PLUGIN_SYSTEM_PATH_1_0 "${pkgs.lib.makeSearchPath "lib/gstreamer-1.0" gstPlugins}" \
      --set GST_PLUGIN_SCANNER "${gst.gstreamer}/libexec/gstreamer-1.0/gst-plugin-scanner" \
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
