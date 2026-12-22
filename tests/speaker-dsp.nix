# Plays loud material through SOF's own code and fails when a listening mode
# overloads or clips: hosts/framework/speaker-dsp/tools/check.py.
{ pkgs }:
let
  sof = import ../hosts/framework/speaker-dsp/sof.nix { inherit pkgs; };
  python = pkgs.python3.withPackages (packages: [
    packages.numpy
    packages.scipy
  ]);
in
pkgs.runCommand "speaker-dsp-test" { SPEAKER_TESTBENCH = sof.testbench; } ''
  ${python}/bin/python3 ${../hosts/framework/speaker-dsp}/tools/check.py > "$out"
''
