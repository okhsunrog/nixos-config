{ pkgs }:
let
  libraries = with pkgs; [
    libei
    at-spi2-core
    dbus
    glib
    gobject-introspection
  ];
  typelibs = with pkgs; [
    at-spi2-core
    (lib.getLib glib)
    gobject-introspection
  ];
in
pkgs.writeShellApplication {
  name = "kwin-mcp-nix";
  runtimeInputs = with pkgs; [
    kdePackages.kwin
    at-spi2-core
    dbus
    bash
    coreutils
    wayland-utils
    wl-clipboard
    wtype
  ];
  text = ''
    export PATH="${pkgs.at-spi2-core}/libexec:$PATH"
    export LD_LIBRARY_PATH="${pkgs.lib.makeLibraryPath libraries}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    export GI_TYPELIB_PATH="${pkgs.lib.makeSearchPath "lib/girepository-1.0" typelibs}''${GI_TYPELIB_PATH:+:$GI_TYPELIB_PATH}"
    # Use a process-local generic theme when the MCP client strips the host's
    # theme variable. Qt's built-in KDE theme can crash during virtual startup.
    export QT_QPA_PLATFORMTHEME="''${QT_QPA_PLATFORMTHEME:-generic}"
    export TMPDIR="''${KWIN_MCP_TMPDIR:-$HOME/tmp_zfs/codex_tmp/kwin-mcp}"
    mkdir -p "$TMPDIR"
    exec "$HOME/.local/share/uv/tools/kwin-mcp/bin/kwin-mcp" "$@"
  '';
}
