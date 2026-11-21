{ ... }:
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
}
