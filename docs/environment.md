# User environment: storage, startup and live updates

This document describes the Framework user's environment in the shared home
used by KDE and Niri. It covers ordinary shell variables, private API keys,
desktop launchers and when changes reach a process. The configuration and
writable files were checked on November 11, 2026.

## Where to put a variable

| Purpose | Source | How it is applied |
| --- | --- | --- |
| System or desktop integration, such as `LIBCLANG_PATH`, Qt integration or the session terminal | NixOS modules under `hosts/framework/`, using options such as `environment.sessionVariables` | Generated system/session configuration, after the normal rebuild and the relevant process startup |
| Ordinary personal shell defaults: XDG paths, editor, development tools, SDK locations and `PATH` | `~/.config/shell/env.sh` | Sourced by the configured shell startup chain; see below |
| Private variables shared by user services, Niri/Dux launches and Rio shells | `~/.config/environment.d/60-secrets.conf`, mode `0600` | Watched automatically by `session-environment.path`; new launches receive the refreshed values |
| Home Manager's generated user-service environment | `~/.config/environment.d/10-home-manager.conf` | Generated and parsed by systemd; edit its Nix source rather than this store-backed link |
| Interactive Bash behavior: history, aliases, completions and prompt helpers | `~/.config/bash/interactive.bash` | Sourced only by the interactive branch of `~/.bashrc` |
| Project dependencies and project-local variables | The project's dev shell and, where configured, `.envrc` | `nix develop` or the authorized direnv hook in that project; no desktop-wide refresh |
| A service's own credentials or overrides | Its Nix module and `Environment=` / `EnvironmentFile=` configuration | When that service starts; system-service secrets can be provisioned by SOPS |

The ordinary shell files are writable files carried in the shared home. This
repository currently manages the refresh helper, systemd units and desktop
integration, but does not generate `env.sh`, `.profile`, `.bash_profile`,
`.bashrc` or `interactive.bash`. A rebuild does not restore their contents from
this document.

The private API-key file is also local writable state. Its values are outside
Git and the Nix store. SOPS-managed system-service credentials are a separate
mechanism; see [secrets and private artifacts](secrets-and-artifacts.md).

Keep each variable in the source appropriate to its consumers. A variable in
`env.sh` is not automatically shared with GUI applications, and a variable
declared only in a project's environment is not a user-session default.

## Ordinary shell environment

`~/.config/shell/env.sh` is POSIX shell code. It currently establishes XDG base
directories, editor defaults, executable search paths, Bun/Vite+ locations,
Java/Android SDK and NDK locations, other tool defaults and the SSH-agent socket
when `XDG_RUNTIME_DIR` is available. `LIBCLANG_PATH` comes from NixOS rather than
this file. Its path helper avoids accumulating duplicate entries when the file
is sourced repeatedly.

The configured user-file chain is:

```text
login Bash
  ~/.bash_profile
    ~/.profile
      ~/.config/shell/env.sh
    ~/.bashrc
      ~/.config/shell/env.sh
      if interactive: ~/.config/bash/interactive.bash

interactive non-login Bash
  ~/.bashrc
    ~/.config/shell/env.sh
    ~/.config/bash/interactive.bash

POSIX login sh using ~/.profile
  ~/.profile
    ~/.config/shell/env.sh
```

The generated NixOS `/etc/profile` and `/etc/bashrc` supply the system setup
around this user-file chain. They are not files to edit by hand. The local
`.profile` also contains a tool-added Coursier `PATH` entry; individual command
wrappers and interactive tool integrations can make further adjustments.

`~/.bashrc` sources `env.sh` before returning for a non-interactive invocation.
That matters when a caller explicitly sources `.bashrc`. A plain `bash -c`
does **not** automatically read `.bashrc`. `bash -lc` follows the login chain;
`BASH_ENV` or an explicit source command can supply a different non-interactive
setup. Do not infer startup-file loading from a comment saying “every shell”.
Other shells need their own startup wiring to consume this POSIX file; fish,
for example, does not automatically read Bash startup files.

After editing ordinary defaults, open a new configured shell. To apply them
to the current compatible shell without replacing it:

```sh
. "$HOME/.config/shell/env.sh"
```

This updates that shell and its future children. The private-file watcher does
not watch `env.sh` or copy its contents into already-running desktop processes.
Host-wide or desktop-wide public defaults belong in the corresponding NixOS
configuration when those consumers need them.

## Private shared variables

Edit the existing file privately:

```sh
nvim ~/.config/environment.d/60-secrets.conf
chmod 600 ~/.config/environment.d/60-secrets.conf
```

Use `environment.d` assignments, for example:

```ini
# Example only; replace the placeholder privately.
EXAMPLE_API_KEY=replace-with-private-value
```

Use names matching `[A-Za-z_][A-Za-z0-9_]*`, with `=` immediately after the
name. Values, quoting and supported variable expansion are parsed by systemd's
environment generator. Do not add `export`, functions or shell commands. The
refresh helper does not execute this file as shell code, so sourcing it is not
the general loading mechanism.

Saving the file is sufficient for the configured new-launch paths. Adding,
changing or removing an assignment needs no Nix rebuild, laptop reboot or
desktop logout. Reloading a running application's configuration is separate
from replacing its process environment.

Only names declared in `60-secrets.conf` are mirrored by the helper. Other
`environment.d` files remain normal systemd inputs; their variables are not
automatically added to the helper's Niri and launcher overlay. The watcher
monitors the designated file and its containing directory, including atomic
editor replacements, rather than every existing file's contents recursively.

## Refresh sequence

Home Manager installs `~/.local/bin/session-environment` and enables two user
units in both desktop profiles:

- `session-environment.path` watches the private file and its directory.
- `session-environment.service` is a oneshot that runs
  `session-environment sync`. It also runs through `default.target` at user
  manager startup, with ordering before `niri.service` and
  `plasma-workspace.target` when those start together.

There is no persistent Python polling process. The helper runs through the
pinned `uv` and Python supplied by the Nix package. A refresh does the following:

1. Takes a runtime lock and reads the current assignment names and the previous
   managed-name list. It checks the file's inode, size and modification time to
   detect a concurrent save, retrying up to three times.
2. Clears existing imports of the managed names, then invokes
   `systemctl --user daemon-reload`. This reruns systemd's environment generators.
   Clearing imports first matters: a previously imported value can otherwise
   override a newly generated value.
3. Reads the user manager's exported environment as JSON and checks that the
   current assignment names were accepted. Secret values stay inside the
   helper; it does not print the environment.
4. Updates D-Bus activation with the current values. D-Bus has no unset method,
   so removed names are sent as empty values there. Removed names are then
   unset in the user manager, after dbus-broker's forwarding of the activation
   update.
5. Writes a Niri environment include and refresh metadata atomically under
   `$XDG_RUNTIME_DIR/session-environment`.
6. If that include changed and a live `NIRI_SOCKET` is available, asks Niri to
   reload its configuration. The compositor stays running. At initial startup,
   Niri can read the generated include directly.

The runtime directory has mode `0700`; the generated files have mode `0600`:

| Runtime file | Contents |
| --- | --- |
| `niri.kdl` | Actual values for the current managed variables; `null` overrides for removed names |
| `state.json` | The source-file fingerprint, active names and historical managed names; no secret values |
| `sync.lock` | Serialization lock for refreshes |

The Niri include is a private runtime copy, not another source to edit. On this
host it is `/run/user/1000/session-environment/niri.kdl`. Runtime state is not
durable configuration and can be regenerated with `session-environment sync`.

The historical managed-name list is needed for removals: simply omitting a name
would leave an old value inherited from a long-running parent. Errors are
reported without subprocess output or parsed values, to avoid writing keys to
the service journal.

## How new processes receive the values

An environment is a per-process snapshot. The refresh changes the inputs used
for future launches; it does not rewrite the environment of a running process.
These are the configured paths:

| Launch path | Mechanism and scope |
| --- | --- |
| Niri hotkeys and other compositor spawns | Niri includes the generated runtime file and reloads its spawn overrides |
| Dux desktop entries and desktop actions | The supported `launchPrefix` setting invokes `session-environment exec` inside the application's systemd scope |
| Rio's configured default shell, including a new tab in an existing Rio process | Rio runs `session-environment shell` before starting the selected login shell |
| Newly started systemd user services | Inherit the refreshed user-manager environment, subject to the service's own environment configuration |
| Newly activated D-Bus services | Receive the activation environment; removal has the empty-value distinction described above |
| Existing shells and applications | Keep their existing environment; start a fresh shell or restart the individual application |

`session-environment exec COMMAND ...` compares the private file's fingerprint
with the refresh state. If a save raced the watcher, it waits for the oneshot
service before launching. It removes all historically managed names from the
inherited environment, copies the active values from the user manager, and
executes the command with its arguments and working directory preserved.
Unrelated inherited variables are retained. The target's own startup code can
subsequently change its environment.

### Dux configuration

The current prefix in `~/.config/dms/settings.json` is:

```text
systemd-run --user --scope /home/okhsunrog/.local/bin/session-environment exec
```

This preserves Dux's application scopes and desktop-entry identity. The
packaged UI supplies its own default prefix, so a service environment variable
alone does not override that default. The Home Manager activation uses the
supported settings field. It fills an empty/default prefix and preserves a
different, explicitly configured prefix. A custom prefix must retain the
helper if it needs this live overlay. Arbitrary plugin-specific launches do not
automatically pass through the desktop-entry launcher.

### Rio configuration

The current `~/.config/rio/config.toml` contains:

```toml
[shell]
program = "/home/okhsunrog/.local/bin/session-environment"
args = ["shell"]
```

`shell` selects `$SHELL`, falling back to the account's login shell, and passes
`-l` before any additional arguments. The selected shell must support that
login option. The overlay is installed before the shell starts, independently
of that shell's own configuration language.

Home Manager adds this stanza only when an existing Rio configuration has no
explicit `shell` setting. It does not replace a custom shell command. When
customizing the shell, keep the helper as the program and use arguments such as
`["exec", "/absolute/path/to/shell", "-l"]` if new tabs need the live overlay.

### Other launch paths and overlapping definitions

The common watcher and Rio integration are installed in KDE as well. The Niri
include and Dux configuration are Niri-specific. There is no equivalent live
patch to every running Plasma launcher in this implementation; the complete
Plasma application-launch matrix has not been validated. The Niri/Dux/Rio
results do not prove it.

SSH/TTY shells, cron jobs, root/system services, containers and programs spawned
by an old IDE or file-manager process do not universally use this helper. An
explicit `session-environment exec` needs the user's runtime directory and a
working systemd user bus. `sudo` and containers have their own environment
policies.

A new window can reuse an existing application process or background server.
Restart that application when its own environment must change. To start a fresh
login shell from an old terminal without closing the existing shell:

```sh
session-environment shell
```

This opens a nested shell; exiting it returns to the original shell and its
original environment.

There is no universal precedence order across all launch paths. Service-local
settings, Niri overrides, the helper, shell startup files, application wrappers
and project hooks apply at different points. In particular, shell startup code
can override a value after the helper has loaded it. Avoid defining the same
variable in several layers when one owner is sufficient.

## Manual refresh and diagnostics

An explicit refresh uses the same path as an automatic save:

```sh
session-environment sync
```

Check the watcher and the latest service result without printing values:

```sh
systemctl --user is-active session-environment.path
systemctl --user show session-environment.service -p Result -p ExecMainStatus
journalctl --user -u session-environment.service -n 30 --no-pager
stat -c '%a %n' ~/.config/environment.d/60-secrets.conf
stat -c '%a %n' "$XDG_RUNTIME_DIR/session-environment/niri.kdl"
```

The oneshot service can be inactive after successful completion; the path unit
should remain active. If necessary, start the installed watcher with
`systemctl --user start session-environment.path`, then run an explicit sync.

For an example key, compare the current terminal's inherited environment with
the user manager's exported environment while printing only presence flags:

```sh
uv run --no-project python - <<'PY'
import json
import os
import subprocess

name = "ELEVENLABS_API_KEY"
result = subprocess.run(
    ["systemctl", "--user", "show-environment", "--output=json"],
    capture_output=True, check=True,
)
manager = json.loads(result.stdout)
print("Current terminal child has a nonempty key:", bool(os.environ.get(name)))
print("User manager exports a nonempty key:", bool(manager.get(name)))
PY
```

Do not paste unfiltered `env`, `printenv`, `systemctl --user show-environment`
output or the generated `niri.kdl` into diagnostics: those contain actual keys.

If the manager is current but a program is stale, identify its launch path and
check the Dux prefix or Rio shell configuration before restarting unrelated
desktop services. If a refresh fails, check the assignment syntax and file
permissions; do not assume a successful file save means successful propagation.
An arbitrary shell command in the file is invalid input, not executable setup.

## Implementation and validation

The implementation is in:

- [Common Home Manager wiring](../hosts/framework/home/common.nix) and
  [profile selection](../hosts/framework/home-manager.nix).
- [Refresh units and launcher package](../hosts/framework/home/session-environment.nix).
- [Parser integration, refresh, launcher and configuration helpers](../hosts/framework/home/session-environment.py).
- [Niri include and Dux activation](../hosts/framework/home/niri.nix).
- [Niri session defaults](../hosts/framework/desktops/niri.nix) and
  [shared development-tool configuration](../hosts/framework/daily-tools.nix).

Changes to those declarative files use the normal
[rebuild workflow](desktop-environments.md#switching-and-rollback). Editing a
private variable's value does not require that workflow. Generated unit links,
store-backed configuration and the installed helper should not be edited in
place.

The [session-environment flake check](../tests/session-environment.nix) runs
[regression tests](../tests/test_session_environment.py) for updates and removal,
stale activation imports, quoting, rejected assignments and a launch racing a
save. Run it from the repository root:

```sh
nix build --no-link .#checks.x86_64-linux.session-environment
```

Recorded live Niri validation on November 5, 2026 exercised adding, changing
and removing a probe variable through compositor launches and Dux desktop-entry
launches. A fresh Rio window received the key, and the configured Rio loader
also passed with POSIX sh and a parent lacking the key. The compositor stayed
running. The shell startup distinction between plain `bash -c` and interactive
Bash was checked separately in an isolated home on November 11. Automated tests
and these recorded observations are distinct from validation of other desktop
or application launch paths.
