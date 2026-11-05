{ pkgs, niri }:
pkgs.runCommand "session-environment-tests"
  {
    nativeBuildInputs = [
      pkgs.uv
      pkgs.python3
      niri
    ];
  }
  ''
    uv run --offline --no-cache --no-project --no-managed-python \
      --python ${pkgs.python3}/bin/python3 ${./test_session_environment.py} \
      ${../hosts/framework/home/session-environment.py}
    touch $out
  ''
