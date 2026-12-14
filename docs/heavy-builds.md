# Heavy builds on Mira

Packages that compile for a long time and are in no public cache are built on
Mira, not on the laptop: the patched kernel with the ZFS and recovery modules,
systemd with the local patch, AyuGram, Floppa, Arctern, niri, Rio, the Dux
suite and the zbm-rs loader parts. `HEAVY` in `scripts/framework-heavy.py`
lists them by derivation name; add a new long compilation there.

The laptop evaluates the configuration and sends the derivations over SSH, so
Mira needs no flake inputs or secrets and builds exactly what the system uses.
Mira signs its builds and the laptop trusts that key
(`nix.settings.trusted-public-keys`).

## Use

`framework-rebuild` fetches what Mira has built and stops when a heavy package
is still missing. Then:

```sh
framework-heavy status    # what is missing and whether Mira has it
framework-heavy build     # build the missing packages on Mira in the background
framework-heavy log -f    # follow the build
framework-rebuild boot    # fetches the results and continues
```

The build keeps running while the laptop sleeps. `status`, `build` and `fetch`
evaluate the whole system, which takes a couple of minutes; flake options go
after `--`, as with `framework-rebuild`.

A failed package does not stop the others; `framework-heavy log` shows the
error, and `framework-heavy build` retries what is still missing. To cancel a
build: `ssh root@10.77.77.100 systemctl stop framework-heavy`.

To compile on the laptop anyway: `framework-rebuild boot --heavy-local`.

Mira is reached at its LAN address. Set `FRAMEWORK_HEAVY_HOST` to use another
route.

For application builds, `framework-apps` starts the remote build automatically.
Use `FRAMEWORK_HEAVY_APPS=1 framework-heavy status` to check the application
profile separately from the system.

## Mira

Nix runs in daemon mode with `/nix` on its own dataset, `okdata/nix`.
`/etc/nix/nix.conf` limits builds to six threads and one job and names the
signing key. Each build runs as the `framework-heavy` unit with a low CPU and
I/O priority and a memory cap, so the other services keep working.

Links in `/var/lib/framework-heavy/roots` keep the three newest result sets.
Run `nix-collect-garbage` on Mira to free the rest.

To move this to another machine: install Nix in daemon mode, create a key with
`nix-store --generate-binary-cache-key`, set `secret-key-files` to it, and put
its public key into `hosts/framework/default.nix`. Link `nix`, `nix-store` and
`nix-daemon` into `/usr/local/bin`: commands sent over SSH do not read the
shell profile that adds Nix to `PATH`.
