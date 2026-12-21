{
  config,
  lib,
  pkgs,
  ...
}:
let
  powerLog = pkgs.writeShellApplication {
    name = "power-log";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      fw-ectool
      gawk
      gnugrep
      gnused
      systemd
      util-linux
    ];
    text = builtins.readFile ./power-log.sh;
  };
in
{
  # Keep Plasma's power profile selector, with the same backend as on Arch.
  # The TuneD module disables power-profiles-daemon and enables UPower.
  services.tuned = {
    enable = true;
    ppdSupport = true;
  };

  services.upower = {
    usePercentageForPolicy = true;
    percentageLow = 20;
    percentageCritical = 10;
    percentageAction = 5;
    criticalPowerAction = lib.mkIf config.boot.loader.zbm-rs.hibernation.enable "Hibernate";
  };

  # Use the guarded hibernation path on the internal installation, while the
  # portable repair system retains ordinary suspend. Leave clamshell use alone.
  services.logind.settings.Login = {
    HandleLidSwitch =
      if config.boot.loader.zbm-rs.hibernation.enable then "suspend-then-hibernate" else "suspend";
    HandleLidSwitchDocked = "ignore";
  };

  # Calendar timers catch up on the RTC wake while user FUSE servers are
  # frozen. Defer maintenance until systemd-sleep has thawed user.slice.
  systemd.services = lib.mkMerge [
    (lib.mkIf config.boot.loader.zbm-rs.hibernation.enable (
      lib.genAttrs
        [
          "fwupd-refresh"
          "logrotate"
          "nix-gc"
          "fstrim"
          "zpool-trim"
        ]
        (_: {
          after = [ "systemd-suspend-then-hibernate.service" ];
        })
    ))

    # The laptop sometimes stays on after hibernation or poweroff, or loses power
    # at the loader. The journal ends before either, so keep the EC's own reasons:
    # https://community.frame.work/t/framework-ultra-series-1-occasionally-not-powering-off-and-or-powering-back-on/85883
    # On battery the EC forgets them after about 30 seconds off.
    (lib.mkIf config.boot.loader.zbm-rs.hibernation.enable {
      power-log = {
        description = "Record why the laptop last lost power";
        wantedBy = [ "multi-user.target" ];
        # A rebuild is neither a boot nor a shutdown.
        restartIfChanged = false;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          StateDirectory = "power-log";
          ExecStart = "${lib.getExe powerLog} boot";
          ExecStop = "${lib.getExe powerLog} shutdown";
        };
      };
      power-log-sleep = {
        description = "Record power state around hibernation";
        wantedBy = [
          "hibernate.target"
          "suspend-then-hibernate.target"
        ];
        before = [ "sleep.target" ];
        unitConfig.StopWhenUnneeded = true;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          StateDirectory = "power-log";
          ExecStart = "${lib.getExe powerLog} before-sleep";
          ExecStop = "${lib.getExe powerLog} after-sleep";
        };
      };
    })

    # virt-what calls `which` to locate its CPUID helper. The packaged TuneD
    # wrapper supplies virt-what but not which in the service's restricted PATH.
    { tuned.path = [ pkgs.which ]; }
  ];

  environment.systemPackages = lib.mkIf config.boot.loader.zbm-rs.hibernation.enable [ powerLog ];

  # Use the firmware's DPTF tables; Meteor Lake needs no custom thermal XML.
  services.thermald.enable = true;
}
