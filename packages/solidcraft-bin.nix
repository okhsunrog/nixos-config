{ pkgs }:
let
  runtimeLibraries = with pkgs; [
    wayland
    libxkbcommon
    libglvnd
    vulkan-loader
    dbus
    libx11
    libxcursor
    libxi
    libxrandr
    libxrender
    libxext
    libxcb
  ];
in
pkgs.stdenvNoCC.mkDerivation rec {
  pname = "solidcraft-bin";
  version = "0.40.0-nightly.20261110.117.1";

  src = pkgs.fetchurl {
    url = "https://github.com/tangency-labs/solidcraft/releases/download/v${version}/solidcraft-${version}-linux-x86_64.tar.gz";
    hash = "sha256-8E/XxZhS4+ZtRHLmCh+uvdZNzhI3bXL+1yFLlXnnF2c=";
  };

  nativeBuildInputs = with pkgs; [
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [ pkgs.stdenv.cc.cc.lib ] ++ runtimeLibraries;
  dontConfigure = true;
  dontBuild = true;
  # Upstream executables are already stripped; retain the release artifacts.
  dontStrip = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    cp -r bin share "$out/"
    substituteInPlace "$out/share/applications/io.tangencylabs.solidcraft.desktop" \
      --replace-fail 'Exec=solidcraft %f' "Exec=$out/bin/solidcraft %f" \
      --replace-fail 'TryExec=solidcraft' "TryExec=$out/bin/solidcraft"
    runHook postInstall
  '';

  postFixup = ''
    for executable in solidcraft solidcraft-cli; do
      wrapProgram "$out/bin/$executable" \
        --prefix LD_LIBRARY_PATH : "${pkgs.lib.makeLibraryPath runtimeLibraries}:/run/opengl-driver/lib" \
        --suffix PATH : "${pkgs.lib.makeBinPath [ pkgs.zenity ]}" \
        --set-default XDG_DATA_DIRS /usr/local/share:/usr/share \
        --prefix XDG_DATA_DIRS : "$out/share:/run/opengl-driver/share"
    done
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    # This nightly's --version still reports the Cargo workspace version.
    # The release tag and fixed archive hash above identify the nightly build.
    "$out/bin/solidcraft" --version | grep -Fx 'solidcraft 0.40.0-rc.3'
    "$out/bin/solidcraft-cli" --version | grep -Fx 'solidcraft-cli 0.40.0-rc.3'
    runHook postInstallCheck
  '';

  meta = {
    description = "SolidCraft parametric CAD, pinned official nightly binaries";
    homepage = "https://github.com/tangency-labs/solidcraft";
    license = with pkgs.lib.licenses; [
      mit
      asl20
    ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "solidcraft";
    sourceProvenance = [ pkgs.lib.sourceTypes.binaryNativeCode ];
  };
}
