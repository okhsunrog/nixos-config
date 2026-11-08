{ pkgs, ... }:
let
  launcher = import ../../../packages/kwin-mcp-launcher.nix { inherit pkgs; };
in
{
  # Keep uv's executable link intact; MCP clients select this launcher instead.
  home.file.".local/bin/kwin-mcp-nix".source = "${launcher}/bin/kwin-mcp-nix";
}
