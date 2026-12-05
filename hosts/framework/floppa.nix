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
    # Both from the Floppa flake, built with nixpkgs-apps rather than the system set.
    package = floppa-vpn.packages.${pkgs.stdenv.hostPlatform.system}.cli;
    guiPackage = floppa-vpn.packages.${pkgs.stdenv.hostPlatform.system}.gui;
  };
  systemd.services.floppa-vpn.wantedBy = [ "multi-user.target" ];
}
