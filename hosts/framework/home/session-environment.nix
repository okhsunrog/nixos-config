{
  config,
  lib,
  pkgs,
  ...
}:
let
  launcher = "${config.home.homeDirectory}/.local/bin/session-environment";
  package = pkgs.writeShellApplication {
    name = "session-environment";
    runtimeInputs = [
      pkgs.systemd
      pkgs.dbus
    ];
    text = ''
      exec ${pkgs.uv}/bin/uv run --offline --no-project --no-cache --no-managed-python \
        --python ${pkgs.python3}/bin/python3 ${./session-environment.py} "$@"
    '';
  };
in
{
  home.file.".local/bin/session-environment".source = "${package}/bin/session-environment";
  systemd.user.services.session-environment = {
    Unit = {
      Description = "Refresh the shared desktop environment";
      Before = [
        "niri.service"
        "plasma-workspace.target"
      ];
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${package}/bin/session-environment sync";
      UMask = "0077";
    };
    Install.WantedBy = [ "default.target" ];
  };
  systemd.user.paths.session-environment = {
    Unit.Description = "Watch the shared environment file";
    Path = {
      PathChanged = [
        "${config.xdg.configHome}/environment.d/60-secrets.conf"
        "${config.xdg.configHome}/environment.d"
      ];
      Unit = "session-environment.service";
    };
    Install.WantedBy = [ "default.target" ];
  };
  home.activation.rioSessionEnvironment = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run ${package}/bin/session-environment configure-rio ${lib.escapeShellArg launcher}
  '';
}
