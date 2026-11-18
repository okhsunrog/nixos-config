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
  version = "0.44.1";

  src = pkgs.fetchurl {
    url = "https://github.com/tangency-labs/solidcraft/releases/download/v${version}/solidcraft-${version}-linux-x86_64.tar.gz";
    hash = "sha256-FkCXdD9v8Rwe65CkMTlkcolV4pdokFIFPk5djSCmQik=";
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

  # The executables dlopen Wayland/X11, Vulkan/EGL and D-Bus themselves, and
  # dlopen honours their RUNPATH. Unlike LD_LIBRARY_PATH it is not inherited
  # by spawned programs such as zenity or xdg-open targets.
  runtimeDependencies = runtimeLibraries;
  appendRunpaths = [ "/run/opengl-driver/lib" ];
  postFixup = ''
    for executable in solidcraft solidcraft-cli; do
      wrapProgram "$out/bin/$executable" \
        --suffix PATH : "${pkgs.lib.makeBinPath [ pkgs.zenity ]}" \
        --set-default XDG_DATA_DIRS /usr/local/share:/usr/share \
        --prefix XDG_DATA_DIRS : "$out/share:/run/opengl-driver/share"
    done
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/bin/solidcraft" --version | grep -Fx 'solidcraft ${version}'
    "$out/bin/solidcraft-cli" --version | grep -Fx 'solidcraft-cli ${version}'
    runHook postInstallCheck
  '';

  meta = {
    description = "SolidCraft parametric CAD, pinned official binaries";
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
