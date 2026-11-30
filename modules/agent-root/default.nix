{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.security.agentRoot;
  tool = pkgs.writeShellApplication {
    name = "agent-root";
    runtimeInputs = [
      pkgs.coreutils
      config.systemd.package
      config.security.sudo.package
    ]
    ++ lib.optional (cfg.snapshotDataset != null) config.boot.zfs.package;
    text =
      builtins.replaceStrings
        [ "@user@" "@dataset@" "@keep@" ]
        [
          (lib.escapeShellArg cfg.user)
          (lib.escapeShellArg (toString cfg.snapshotDataset))
          (toString cfg.keepSnapshots)
        ]
        (builtins.readFile ./agent-root.sh);
  };
in
{
  options.security.agentRoot = {
    enable = lib.mkEnableOption "passwordless sudo only inside a window opened with `sudo agent-root on`";
    user = lib.mkOption { type = lib.types.str; };
    snapshotDataset = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "ZFS dataset snapshotted each time the window opens.";
    };
    keepSnapshots = lib.mkOption {
      type = lib.types.ints.positive;
      default = 5;
      description = "How many of those snapshots to keep.";
    };
  };
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.users.users ? ${cfg.user};
        message = "security.agentRoot.user must be a configured user";
      }
    ];
    # The last matching sudoers rule wins and extraConfig follows every rule, so a
    # grant in this directory overrides the password requirement. /run is a
    # tmpfs: a reboot closes the window.
    security.sudo.extraConfig = "@includedir /run/sudoers.d";
    systemd.tmpfiles.rules = [ "d /run/sudoers.d 0755 root root -" ];
    environment.systemPackages = [ tool ];
  };
}
