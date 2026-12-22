# Speaker correction on the audio DSP (SOF).
# docs/speaker-dsp.md has the listening modes, the rollback and retuning.
{ pkgs, ... }:
let
  inherit (import ./sof.nix { inherit pkgs; }) topology;

  # What the speakers get by default: dsp or soft (docs/speaker-dsp.md).
  defaultMode = "dsp";

  blobs =
    pkgs.runCommand "framework-speaker-blobs" { nativeBuildInputs = [ pkgs.python3Minimal ]; }
      ''
        python3 ${./build-blobs.py} ${./tuning.json} "$out"
      '';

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
