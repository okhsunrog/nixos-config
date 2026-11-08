# KDE and Niri with a shared home

Both boot entries use `novafs/nixos0/data/home`. The parent NixOS generation
starts KDE; the `niri` specialisation starts Niri and the Dux suite. ZFSBootMenu,
UID/GID, Nextcloud and tmp_zfs mounts are unchanged. Applications, credentials,
browser profiles, projects and ordinary configuration remain shared.

## Desktop exceptions

`framework.environments.homeMode` is `shared` on this laptop. The module also
retains `separate` for disposable experiments and older configurations. Shared
entries must agree on their dataset and backup policy. They do not mount the
primary home a second time or bind individual source checkouts.

`configProfiles` contains opt-in exceptions:

- `mutableFiles`: regular files saved and restored before login. The laptop
  selects only GTK3/GTK4 `gtk.css` and `settings.ini`. GTK bookmarks stay shared.
- `dconfKeys`: only six `/org/gnome/desktop/interface/` appearance keys are
  exchanged. Other applications retain their shared dconf database.
- `bindDirectories`: optional writable directories mounted from the selected
  profile. The laptop currently needs none. The VM exercises this facility.

Prepared state lives in `/home/.desktop-profiles/okhsunrog/`, owned by root with
mode 0700. Each desktop has its saved file contents and appearance keys. The
active files remain ordinary writable files at their usual paths, supporting
applications that save with atomic replacement. No logout hook or background
synchronizer is involved. Symlinks in mutable paths are rejected.

Before switching, the helper durably saves the outgoing state and an incoming
transaction. A power interruption is recovered by replaying the incoming
transaction before allowing login. Missing preparation, invalid paths or a
failed restore prevent user sessions and the greeter from starting. The boot
service is not restarted by a same-profile rebuild.

Niri-only state such as `~/.config/dms` can simply remain in the shared home:
Plasma does not consume it. KWin/Plasma settings also remain in place. Neither
whole `.config` nor whole GTK or dconf directories are isolated.

## Home Manager and session services

Both desktops activate Home Manager. `home/common.nix` establishes the common
user configuration; `home/kde.nix` and `home/niri.nix` select desktop-specific
managed files and services. Home Manager removes its obsolete managed links
when changing profiles; writable Dux includes, settings and other unmanaged
application data remain. Existing file collisions fail rather than being
silently renamed into backup files.

Dux Shell, Calendar, Files and Search start only in Niri. Dux Greeter remains
specific to that specialisation. Qt platform theme, terminal and cursor
variables are selected by the Niri system/session configuration, without
changing the shared default cursor or shell startup files. The Niri config
retains its writable generated includes and GUI preferences.

## Isolated desktop automation

`~/.local/bin/kwin-mcp-nix` wraps the uv-installed kwin-mcp server with the
pinned KWin, AT-SPI launcher, libei and GI typelibs. MCP clients should select
this executable instead of uv's plain `kwin-mcp` entrypoint. The wrapper is
shared by KDE and Niri; it does not require changing the active desktop.

Clients that filter environment variables get a process-local generic Qt
theme, avoiding a Qt KDE-theme crash during virtual KWin startup. An explicitly
inherited platform theme is preserved. This changes no desktop theme files.

Temporary files default to `~/tmp_zfs/codex_tmp/kwin-mcp`; `KWIN_MCP_TMPDIR`
overrides that directory. Use virtual sessions with `isolate_home=true` to keep
application settings separate, and stop the session after testing. Restart an
already-running MCP connection after selecting the launcher.

## Independent application themes

In the Niri specialisation Dux owns GTK and Qt colors. Both Qt5 and Qt6 load
`qtengine`, built from the same pinned source with separate major-version
dependencies. Dux points its writable `~/.config/qtengine/config.json` at the
generated `DankMatugen.colors` and updates it on theme changes. The plugin
supplies both the Qt palette and KDE's per-process color-scheme property;
`~/.config/kdeglobals` remains Plasma's configuration. Applications should use
their default/system color scheme; Kate's editor can follow it automatically.

Dux's GTK script is configured to keep its modified adw-gtk3 copies under
`~/.local/share/niri/themes/Dux-adw-gtk3{,-dark}`, rather than shadowing themes in the shared
`~/.local/share/themes`. Only Niri prepends that resource directory to
`XDG_DATA_DIRS`. The `Dux-` name prefix also prevents existing shared adw-gtk3
copies from winning GTK's user-theme lookup. `DMS_MANAGE_GTK=1` explicitly enables the GTK integration on
the first generated palette; the normal Dux theme-generation callback applies
later changes. The four GTK configuration files and six dconf appearance keys
still use the existing prepared desktop profiles. Bookmarks stay shared.

Qt platform variables and these Dux controls are confined to Niri. The shared
`XDG_CONFIG_HOME` and `XDG_DATA_HOME` are not redirected, and no global
`environment.d` override is installed. KDE keeps its native Qt integration and
its saved GTK appearance. The `dux-theming` check exercises both real Qt
plugins, live palette changes, KDE color-scheme handling and GTK resource
isolation; desktop-profile roundtrips are covered by `environments`.

Shared private variables remain in `~/.config/environment.d/60-secrets.conf`
(mode `0600`, outside Git and the Nix store). `session-environment.path` watches
the file and refreshes the systemd user environment, D-Bus activation and Niri's
spawn environment after saves, including atomic editor replacements. Niri reads
a generated mode `0600` include under `$XDG_RUNTIME_DIR/session-environment`;
the compositor does not restart. Dux launches and Rio's default login shell use
`session-environment` before executing the requested program, so they also
receive updates when their parent process predates the edit. This works with
any login shell. It preserves explicitly configured Rio shells. Already running
applications retain their own environment and need restarting to receive changes;
the desktop session and laptop do not. `session-environment sync` also performs
an explicit refresh. The `session-environment` check covers updates, removal,
quoting and launches that race a save.

Live Niri validation on November 5 exercised adding, changing and removing a
probe variable through compositor launches, Dux desktop-entry launches and a
fresh Rio window. The Rio loader also passed with POSIX sh and a parent lacking
the API key. The compositor remained running throughout.

Physical Niri validation on October 31 confirmed that Qt5/Qt6 use the real
Breeze base style, not Qtengine's Fusion fallback. Kate's window and automatic
editor theme were checked visually. Runtime GTK3/GTK4 probes followed both
light and dark modes; tracing GTK3 file opens confirmed it reads the private
`Dux-adw-gtk3` resources. Shared `kdeglobals` and the saved KDE profile remained
byte-identical. Physical reboot into KDE and back remains an owner acceptance
step. Existing applications may need restarting; a fresh login also refreshes
the compositor's inherited resource paths for every launch route.

Dux owns cursor selection through its settings and `niri/dms/cursor.kdl`.
Bibata is the Niri session fallback. The packaged Dux cursor update only sends
resources to the current XWayland server; it does not rewrite shared
`~/.Xresources` or create timestamped backups alongside that file.

`kde-mimeapps.list` and `niri-mimeapps.list` select Dolphin and Dux Files
respectively, without rewriting the shared `mimeapps.list`. Portals are
selected in the NixOS desktop modules. Common autostart entries are preserved.

KWallet and VKey state stay shared. The Niri Secret Service waits for the
notify-ready `niri.service`, which imports the compositor environment, and
restarts on failure. Actual wallet unlock and TPM signing must still be checked
in the physical session; the encrypted-pool VM is not a TPM acceptance test.

## Explicit preparation and migration

A rebuild never prepares profile contents or imports files. First build the
manifest and review both dry runs, from the currently active KDE profile:

```sh
nix build .#nixosConfigurations.framework.config.system.build.frameworkEnvironments \
  --out-link result-environments
sudo uv run --offline --no-project --no-managed-python \
  modules/framework-environments/home.py --manifest result-environments \
  prepare-profiles --source kde=/home/okhsunrog --source niri=/PATH/TO/NIRI/HOME
sudo uv run --offline --no-project --no-managed-python \
  modules/framework-environments/home.py --manifest result-environments \
  migrate-settings --from /PATH/TO/NIRI/HOME
```

Add `--apply` separately after reviewing each plan. `prepare-profiles` refuses
to overwrite existing state. It reads the four mutable files and selected dconf
keys from each source; it does not replace any active files or dconf settings.
Its source for the current desktop must be the actual live user home.

`migrate-settings` imports only the enumerated Niri/Dux configuration, calendar
state and generated theme resources. It skips identical existing files and
refuses conflicts. It never merges browser databases, wallets, credentials,
repositories or arbitrary home contents. Source homes remain unchanged. Repos
must be reconciled with Git before retiring the old home.

After preparation, `framework-rebuild boot` can publish a new generation.
Reboot and select its parent KDE entry or Niri specialisation. Installation
and first physical reboot are separate from building and VM validation.

Profile layout changes require explicit preparation; a rebuild cannot silently
add new isolated paths. The current preparation command deliberately refuses
an existing profile root, so changing a prepared layout requires a reviewed
migration procedure rather than resetting it.

## Switching and rollback

`framework-home preflight` checks datasets, keys and prepared profile state.
For live activation it also compares the running desktop, home mode and
profile layout, then verifies configured bind mounts. Cross-desktop changes
require `boot` followed by reboot, even though the dataset stays the same.
The check is also registered with NixOS `system.preSwitchChecks`, covering
direct `switch-to-configuration` calls as well as the rebuild wrapper.
Same-profile rebuilds remain supported.

`scripts/rebuild-framework.sh switch` selects the desktop from the active
system manifest. In KDE it switches to the parent configuration; in Niri it
checks the Niri manifest, installs the complete parent generation for boot,
then activates its Niri specialisation with `test`. The system profile retains
the parent generation and both boot choices. A missing specialisation or a
failed home/profile check stops the rebuild without falling back to KDE.
The `boot` and `build` actions continue to target the complete parent generation.

Version 1 manifests and separate-home preparation remain readable. The helper
never destroys datasets. Retain `novafs/nixos0/data/home-niri` and its snapshots
until the user explicitly retires them; old generations can still reference
that dataset. Older KDE generations lack the new Home Manager and profile
activation logic: they can boot, but see the last active shared appearance
files. Use the new KDE entry for routine desktop switching. Booting an old
system does not roll back shared application data or their database formats.

## Backups and tests

The one shared home retains Arctern local snapshots and Mira replication.
Dataset names are deduplicated per job. Conflicting backup policies for one
shared home are rejected. The retired Niri dataset is not a second active home
backup job; its existing snapshots are retained. Root, Nextcloud and tmp_zfs
policies are unchanged.

`checks.environments` covers module evaluation, manifests and profile helper
regressions, including interrupted restore and atomic GUI edits. The encrypted
`checks.environments-vm` boots both separate-home and shared-home systems,
checks profile mounts, Home Manager cleanup, common app data, Nextcloud/tmp,
live-switch refusal and repeated desktop changes. Actual graphics, Dux UI,
KWallet and VKey behavior still require physical-session verification.
