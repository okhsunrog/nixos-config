{ lib, pkgs, ... }:
{
  imports = [
    ./session-environment.nix
    ./kwin-mcp.nix
    ./codex.nix
  ];
  home.username = "okhsunrog";
  home.homeDirectory = "/home/okhsunrog";
  home.stateVersion = "26.05";
  programs.home-manager.enable = true;
  xdg.enable = true;

  home.packages = [ pkgs.imv ];
  # Default image viewer for both desktops. mimeapps.list stays a writable file
  # shared with KDE, so set the association with xdg-mime rather than
  # xdg.mimeApps, which would replace the file with a read-only store link.
  home.activation.imvDefault = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run ${pkgs.xdg-utils}/bin/xdg-mime default imv-dir.desktop \
      image/png image/jpeg image/jpg image/gif image/webp image/bmp image/tiff \
      image/svg+xml image/heif image/avif image/jxl image/qoi
  '';

  # Start/stop manually; closing the lid otherwise follows the normal logind policy.
  systemd.user.services.temporary-ignore-lid = {
    Unit.Description = "Temporarily ignore laptop lid closure";
    Service = {
      Type = "exec";
      ExecStart = "${pkgs.systemd}/bin/systemd-inhibit --what=handle-lid-switch --who=temporary-ignore-lid --why='Lid suspend disabled manually' --mode=block ${pkgs.coreutils}/bin/sleep infinity";
      Restart = "on-failure";
    };
  };
}
