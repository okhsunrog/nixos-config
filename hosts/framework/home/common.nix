{ pkgs, ... }:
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
