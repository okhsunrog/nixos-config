{ pkgs, src }:
let
  manifest = builtins.fromTOML (builtins.readFile "${src}/Cargo.toml");
in
(pkgs.rio.override { rustPlatform = pkgs.rustPackages_1_100.rustPlatform; }).overrideAttrs (old: {
  version = "${manifest.workspace.package.version}-main-${builtins.substring 0 8 src.rev}";
  inherit src;
  cargoDeps = pkgs.rustPlatform.importCargoLock { lockFile = "${src}/Cargo.lock"; };
  cargoBuildFeatures = [
    "x11"
    "wayland"
    "wgpu"
    "audio"
  ];
  cargoCheckFeatures = [
    "x11"
    "wayland"
    "wgpu"
    "audio"
  ];
  # Rio validates that ~ opens as a directory. The sandbox's default HOME is absent.
  preCheck = (old.preCheck or "") + ''
    export HOME="$TMPDIR/home"
    mkdir -p "$HOME"
    export FONTCONFIG_FILE=${pkgs.makeFontsConf { fontDirectories = [ ]; }}
  '';
  # Include the fork's text shaping, keyboard and theme regression tests.
  cargoTestFlags = [
    "-p"
    "rioterm"
    "-p"
    "rio-backend"
    "-p"
    "rio-vt"
    "-p"
    "sugarloaf"
  ];
  buildInputs = old.buildInputs ++ [
    pkgs.alsa-lib
    pkgs.oniguruma
  ];
  runtimeDependencies = old.runtimeDependencies ++ [ pkgs.alsa-lib ];
  RUSTONIG_DYNAMIC_LIBONIG = "1";
  CARGO_PROFILE_RELEASE_LTO = "thin";
  postPatch = (old.postPatch or "") + ''
    substituteInPlace misc/com.rioterm.Rio.metainfo.xml \
      --replace-fail 'com.rioterm.Rio.desktop' 'rio.desktop'
  '';
  postInstall = old.postInstall + ''
    install -D -m 644 misc/com.rioterm.Rio.metainfo.xml -t $out/share/metainfo
  '';
  meta = old.meta // {
    homepage = "https://github.com/okhsunrog/rio/tree/nixos-main-with-fixes";
  };
})
