# Built from the SOF sources: the DSP topology, and SOF's own audio code for the
# host, which tools/ and tests/speaker-dsp.nix use to try a tuning offline.
{ pkgs }:
let
  src = pkgs.fetchFromGitHub {
    owner = "thesofproject";
    repo = "sof";
    tag = "v2.14.1";
    hash = "sha256-5lzCeUmxx/bmdq9+aCFPdX1JE6I8mYXtZRnQ6bB1+I8=";
  };
in
rec {
  # The stock HDA topology plus a stereo matrix and a limiter behind the
  # multiband compressor. All modules are built into Intel's signed firmware, so
  # the source only has to match its ABI, not its exact version.
  topology = pkgs.stdenvNoCC.mkDerivation {
    pname = "sof-hda-fw13-topology";
    version = "2.14.1";
    inherit src;
    patches = [ ./topology.patch ];
    nativeBuildInputs = [ pkgs.alsa-utils ];
    buildPhase = ''
      runHook preBuild
      export ALSA_CONFIG_DIR=$PWD/tools/topology/topology2
      { cat "$ALSA_CONFIG_DIR/sof-hda-generic.conf"; bash "$ALSA_CONFIG_DIR/get_abi.sh" "$PWD" ipc4; } > full.conf
      alsatplg -I "$ALSA_CONFIG_DIR" -p -c full.conf -o sof-hda-fw13.tplg \
        -D HDA_CONFIG=efx,EFX_DRC_COMPONENT=multiband,PLATFORM=mtl,DEEPBUFFER_FW_DMA_MS=100
      runHook postBuild
    '';
    installPhase = ''
      runHook preInstall
      install -Dm644 -t "$out/lib/firmware/intel/sof-ipc4-tplg" sof-hda-fw13.tplg
      runHook postInstall
    '';
  };

  testbench = pkgs.stdenv.mkDerivation {
    pname = "sof-testbench";
    version = "2.14.1";
    inherit src;
    nativeBuildInputs = [
      pkgs.cmake
      pkgs.python3
    ];
    hardeningDisable = [ "all" ];
    postPatch = ''
      patchShebangs scripts
      grep -rl /usr/include/alsa tools --include=CMakeLists.txt \
        | xargs sed -i 's#/usr/include/alsa#${pkgs.alsa-lib.dev}/include/alsa#'
    '';
    cmakeDir = "../tools/testbench";
    installPhase = ''
      runHook preInstall
      install -Dm755 -t "$out/bin" sof-testbench4
      ln -s ${topology}/lib/firmware/intel/sof-ipc4-tplg/sof-hda-fw13.tplg "$out/speaker.tplg"
      runHook postInstall
    '';
  };
}
