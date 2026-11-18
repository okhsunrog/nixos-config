# User environment

## Where to put a variable

| Purpose | Where | Applied |
| --- | --- | --- |
| System or desktop integration (`LIBCLANG_PATH`, Qt, session terminal) | NixOS modules in `hosts/framework/`, e.g. `environment.sessionVariables` | After a rebuild and a new session |
| Personal shell defaults: XDG paths, editor, tools, SDKs, `PATH` | `~/.config/shell/env.sh` | New shells |
| Private API keys shared by desktop apps, services and Rio | `~/.config/environment.d/60-secrets.conf`, mode `0600` | New launches, automatically on save |
| Interactive Bash: history, aliases, prompt | `~/.config/bash/interactive.bash` | New interactive shells |
| Project dependencies and variables | The project's dev shell or `.envrc` | `nix develop` or direnv in that project |
| A service's own settings or credentials | Its Nix module (`Environment=`, `EnvironmentFile=`, SOPS) | When the service starts |

The shell files and the secrets file are ordinary files in the home; this
repository does not generate them. A variable in `env.sh` does not reach GUI
applications.

## Shell startup

```text
login Bash:        ~/.bash_profile → ~/.profile → env.sh, then ~/.bashrc
interactive Bash:  ~/.bashrc → env.sh, then interactive.bash
```

`bash -c` reads none of these; `bash -lc` follows the login chain. To apply an
edited `env.sh` to the current shell: `. ~/.config/shell/env.sh`.

## Private keys

Edit `~/.config/environment.d/60-secrets.conf` with `NAME=value` lines (systemd
`environment.d` syntax: no `export`, no shell code). Saving is enough: no
rebuild, logout or reboot.

`session-environment.path` watches the file and runs `session-environment sync`,
which updates the systemd user manager, D-Bus activation and Niri. New processes
then get the values:

- Niri hotkeys and spawns.
- Dux desktop entries, through the launch prefix in `~/.config/dms/settings.json`:
  `systemd-run --user --scope ~/.local/bin/session-environment exec`.
- New Rio tabs and windows, whose shell is `session-environment shell`.
- Newly started user services and D-Bus services.

Running processes keep their old environment; restart them. In an old terminal,
`session-environment shell` opens a nested shell with current values. KDE gets
the user-manager values but has no live launcher integration.

## Diagnostics

```sh
session-environment sync
systemctl --user is-active session-environment.path
journalctl --user -u session-environment.service -n 30 --no-pager
```

Never paste the output of `env`, `printenv`, `systemctl --user show-environment`
or `$XDG_RUNTIME_DIR/session-environment/niri.kdl`: they contain the keys.

The implementation is in `hosts/framework/home/session-environment.{nix,py}`;
`nix build .#checks.x86_64-linux.session-environment` tests it.
