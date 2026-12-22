# Speaker correction on the audio DSP (SOF).
# docs/speaker-dsp.md has the listening modes, the rollback and retuning.
{ pkgs, ... }:
let
  # What the speakers get by default: dsp or soft (docs/speaker-dsp.md).
  defaultMode = "dsp";

  blobs =
    pkgs.runCommand "framework-speaker-blobs" { nativeBuildInputs = [ pkgs.python3Minimal ]; }
      ''
        python3 ${./build-blobs.py} ${./tuning.json} "$out"
      '';

  # The stock HDA topology plus a stereo matrix and a limiter behind the
  # multiband compressor. All modules are built into Intel's signed firmware, so
  # the source only has to match its ABI, not its exact version.
  topology = pkgs.stdenvNoCC.mkDerivation {
    pname = "sof-hda-fw13-topology";
    version = "2.14.1";
    src = pkgs.fetchFromGitHub {
      owner = "thesofproject";
      repo = "sof";
      tag = "v2.14.1";
      hash = "sha256-5lzCeUmxx/bmdq9+aCFPdX1JE6I8mYXtZRnQ6bB1+I8=";
    };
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

  ucm = pkgs.runCommand "framework-alsa-ucm-conf" { } ''
    cp -r --no-preserve=mode ${pkgs.alsa-ucm-conf}/share/alsa/ucm2 "$out"
    substitute ${./ucm-device.conf} device.conf --subst-var-by blobs ${blobs} --subst-var-by mode ${defaultMode}
    cat device.conf >> "$out/Intel/sof-hda-dsp/HiFi-sof.conf"
  '';

  speaker-mode = pkgs.writeShellApplication {
    name = "speaker-mode";
    runtimeInputs = with pkgs; [
      alsa-utils
      coreutils
      diffutils
      gnused
      libnotify
      sof-tools
    ];
    text = builtins.replaceStrings [ "@blobs@" ] [ "${blobs}" ] (builtins.readFile ./speaker-mode.sh);
  };

  speaker-driver = pkgs.writeShellApplication {
    name = "speaker-driver";
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      kmod
      systemd
    ];
    text = builtins.readFile ./speaker-driver.sh;
  };
in
{
  hardware.firmware = [ topology ];
  # The kernel picks SOF by itself only when the laptop has DSP-attached
  # microphones; this one has them on the codec.
  boot.extraModprobeConfig = ''
    options snd-intel-dspcfg dsp_driver=3
    options snd-sof tplg_filename=sof-hda-fw13.tplg
  '';
  # Overriding alsa-ucm-conf itself would rebuild everything that uses alsa-lib.
  systemd.user.services = {
    pipewire.environment.ALSA_CONFIG_UCM2 = "${ucm}";
    wireplumber.environment.ALSA_CONFIG_UCM2 = "${ucm}";
  };
  environment.systemPackages = [
    speaker-mode
    speaker-driver
  ];
}
