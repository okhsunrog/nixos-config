{
  config,
  lib,
  pkgs,
  dux-greeter,
  dux-files,
  niriPatched,
  ...
}:
{
  # Nixpkgs now ships its own Dux 2.1 modules. Keep the pinned v2.0.0 flake
  # modules until Dux is deliberately moved to the Nixpkgs packages.
  disabledModules = [ "programs/dux-files.nix" ];
  imports = [
    (import ../../../packages/dux-greeter-module.nix { inherit dux-greeter; })
    dux-files.nixosModules.default
  ];
  programs.niri.enable = true;
  programs.niri.package = niriPatched;
  programs.niri.useNautilus = false;
  environment.sessionVariables = {
    TERMINAL = "rio";
    QT_QPA_PLATFORMTHEME = "qtengine";
    QT_QPA_PLATFORMTHEME_QT6 = "qtengine";
    # Only this specialisation discovers Dux's modified GTK theme resources.
    XDG_DATA_DIRS = lib.mkBefore [ "/home/okhsunrog/.local/share/niri" ];
    XCURSOR_THEME = "Bibata-Modern-Ice";
    XCURSOR_SIZE = "24";
  };
  programs.xwayland.enable = true;
  services.displayManager.defaultSession = "niri";
  programs.dms-greeter = {
    enable = true;
    compositor.name = "niri";
    configHome = "/home/okhsunrog";
    logs = {
      save = true;
      path = "/var/lib/dms-greeter/greeter.log";
    };
  };
  # Dux Greeter uses greetd's PAM service. Override its auth substack rather
  # than the generic login stack, which is also used by console logins.
  security.pam.services = {
    greetd.rules.auth.login.modulePath = lib.mkForce "greetd-password";
    greetd-password = {
      fprintAuth = false;
      allowNullPassword = false;
    };
    # Dux Shell runs its own fingerprint PAM context alongside this password
    # context, so either method can unlock without blocking the other.
    dankshell = {
      fprintAuth = false;
      allowNullPassword = false;
    };
  };
  programs.dux-files = {
    enable = true;
    # The Home Manager module owns the single session service.
    systemd.enable = false;
    portal = {
      enable = true;
      preferred = true;
      desktop = "niri";
    };
  };
  xdg.portal.config.niri."org.freedesktop.impl.portal.FileChooser" = lib.mkForce "dfiles";
  # Preserve the user's existing passwordless wallet and application keys.
  services.gnome.gnome-keyring.enable = lib.mkForce false;
  services.dbus.packages = [ pkgs.kdePackages.kwallet ];
  systemd.user.services.niri-secret-service = {
    description = "KWallet Secret Service for the Niri session";
    partOf = [ "graphical-session.target" ];
    wantedBy = [ "graphical-session.target" ];
    after = [ "niri.service" ];
    serviceConfig = {
      ExecStart = "${pkgs.kdePackages.kwallet}/bin/ksecretd";
      Restart = "on-failure";
      RestartSec = 2;
    };
  };
  xdg.portal.extraPortals = [ pkgs.kdePackages.kwallet ];
  xdg.portal.config.niri."org.freedesktop.impl.portal.Secret" = lib.mkForce "kwallet";
  services.udisks2.enable = true;
  services.gvfs.enable = true;
  services.accounts-daemon.enable = true;
  security.polkit.enable = true;
  # TuneD already provides the power-profiles D-Bus API and UPower on this host.
  environment.systemPackages = [
    (import ../../../packages/qtengine.nix { inherit pkgs; })
    pkgs.kdePackages.breeze
    pkgs.kdePackages.breeze.qt5
    pkgs.kdePackages.kwalletmanager
    pkgs.xwayland-satellite
  ];
}
