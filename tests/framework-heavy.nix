{ pkgs }:
pkgs.runCommand "framework-heavy-tests"
  {
    nativeBuildInputs = [
      pkgs.uv
      pkgs.python3
    ];
  }
  ''
    uv run --offline --no-cache --no-project --no-managed-python \
      --python ${pkgs.python3}/bin/python3 ${./test_framework_heavy.py} \
      ${../scripts/framework-heavy.py}
    touch $out
  ''
