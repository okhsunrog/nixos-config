{
  pkgs,
  floppa-vpn,
  ...
}:
{
  services.floppa-vpn = {
    enable = true;
    autostart = true;
    keepBuildDependencies = true;
    users = [ "okhsunrog" ];
    guiPackage = floppa-vpn.packages.${pkgs.stdenv.hostPlatform.system}.gui;
  };
  systemd.services.floppa-vpn.wantedBy = [ "multi-user.target" ];
}
