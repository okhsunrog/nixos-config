# KDE and Niri with a shared home

The parent NixOS generation starts KDE; the `niri` specialisation starts Niri
with the Dux suite. Both use the same home (`novafs/nixos0/data/home`), so
applications, credentials, browser profiles and projects are shared. Both
activate Home Manager: `home/common.nix`, plus `home/kde.nix` or `home/niri.nix`.

## Switching desktops

Pick the KDE entry or the Niri specialisation in the zbm-rs menu.
`framework-rebuild switch` activates the desktop you are running; changing to
the other desktop needs `framework-rebuild boot` and a reboot.
`framework-home preflight` (also run before every switch) refuses a live switch
across desktops.

## What differs between the desktops

`framework.environments.configProfiles` lists the only per-desktop state:

- GTK3/GTK4 `gtk.css` and `settings.ini`;
- six `/org/gnome/desktop/interface/` dconf appearance keys.

They are saved and restored at boot from `/home/.desktop-profiles/okhsunrog/`.
Everything else, including `.config`, stays shared. Changing this list needs a
deliberate migration with `modules/framework-environments/home.py`; a rebuild
never moves personal files.

Also per desktop:

- In Niri, Dux owns GTK and Qt colors. Qt5/Qt6 load `qtengine`, which follows
  Dux's generated palette. Dux's GTK themes live in
  `~/.local/share/niri/themes/Dux-adw-gtk3{,-dark}`, so KDE never sees them.
- Dux sets the cursor (`niri/dms/cursor.kdl`); Bibata is the fallback.
- `kde-mimeapps.list` and `niri-mimeapps.list` choose Dolphin or Dux Files.
- Dux Shell, Calendar, Files, Search and the greeter run only in Niri.

## kwin-mcp

`~/.local/bin/kwin-mcp-nix` runs the uv-installed kwin-mcp server with the
pinned KWin, AT-SPI and libei. Point MCP clients at it rather than at uv's
`kwin-mcp`. Its temporary files go to `~/tmp_zfs/codex_tmp/kwin-mcp`
(`KWIN_MCP_TMPDIR` overrides). Use `isolate_home=true` in virtual sessions.

## Tests

`checks.environments` tests the profile helper; `checks.environments-vm` boots
both desktops on an encrypted pool; `checks.dux-theming` tests the Qt and GTK
theming.
