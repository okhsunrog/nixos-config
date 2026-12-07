# Framework NixOS

NixOS unstable with KDE Plasma and Niri on the Framework Laptop 13 (Intel Core
Ultra Series 1). It lives in `novafs/nixos0/root` and boots through zbm-rs with
owner-signed kernels, initrds and modules.

## Layout

| Dataset | Mounted at |
| --- | --- |
| `novafs/nixos0/root` | `/`, including `/boot` and `/nix` |
| `novafs/nixos0/data/home` | `/home` |
| `novafs/nextcloud`, `novafs/tmp_zfs_home` | `~/Nextcloud`, `~/tmp_zfs` (outside `nixos0`) |

`/nix` stays in the root dataset so a root snapshot contains a complete,
bootable system. Restoring root does not restore `/home`. Datasets are mounted
only through `fileSystems`; a new dataset needs a configuration change.

## Rebuilding

Run as your normal user, never with sudo; the script asks for sudo where needed:

```sh
framework-rebuild switch   # build and activate now
framework-rebuild boot     # activate at the next boot (needed to change desktop)
framework-rebuild build    # build only
```

`framework-rebuild` runs `scripts/rebuild-framework.sh` from `/etc/nixos`
(a link to this repository). Build options go after `--`, e.g.
`framework-rebuild boot -- --max-jobs 2`. Besides building, it signs changed
kernel modules, prepares and signs the zbm-rs EFI image and publishes the new
generation. Plain `nixos-rebuild` skips the signing steps.

Long compilations (the kernel, AyuGram, Floppa and others) run on Mira:
`framework-rebuild` stops when one is missing and `framework-heavy build`
starts it there. See [heavy builds](docs/heavy-builds.md).

## Updating

- Nixpkgs and other branch-following inputs: `nix flake update nixpkgs`
  (or `nix flake update` for all of them), then rebuild.
- Inputs pinned to a commit or tag in `flake.nix` (`niri-upstream`, `zbm-rs`,
  `zbm-rescue`, `insyde-src`, the `dux-*` suite): change the revision or tag in
  the URL, then `nix flake update NAME`.
- Packages pinned in `packages/` (SolidCraft, ChatGPT, Yandex, private
  artifacts): change version and hash in the file.
- AyuGram and Floppa are built with their own Nixpkgs, `nixpkgs-apps`, so a
  system update does not rebuild them. Changing its revision in `flake.nix`
  rebuilds both; `nix flake update` also rebuilds Floppa when its repository
  has new commits.

Commit, then rebuild.

## Local builds and patches

**Niri** (`packages/niri.nix`) is upstream plus `patches/niri/`:

- `transparent-screen-capture.patch`: [PR #4723](https://github.com/niri-wm/niri/pull/4723),
  adds `block-out-from "screen-capture" kind="transparent"` to window and layer rules;
- `hide-private-resize-snapshots.patch`: a hidden window's snapshot no longer
  shows during resize;
- `hide-private-tab-indicators.patch`: hidden windows' tab indicators are left
  out of captures.

After updating `niri-upstream`, fix any patch conflicts and run
`nix build .#niri .#checks.x86_64-linux.niri-capture-config`.

**Rio** is built from the `nixos-main-with-fixes` branch of
[okhsunrog/rio](https://github.com/okhsunrog/rio/tree/nixos-main-with-fixes):
upstream main plus PRs #1957 and #1964. After updating the branch, run
`nix flake update rio-src`.

## Signing keys

Owner keys live in root-only `/var/lib/secureboot` (db, IMA, PCR) and
`/var/lib/sbctl` (PK, KEK, db, GUID), never in Git or the Nix store. Their
public certificates are in `hosts/framework/public`. The `signed-modules` input
(`/var/lib/zbm-rs-public/framework-modules`) holds the signed kernel modules;
`framework-rebuild` regenerates it when the kernel or module sources change.

## Recovery

- Boot problems and rescue: [boot and recovery](docs/boot-recovery.md).
- Lost keys or a rebuild from another system:
  [secrets and private artifacts](docs/secrets-and-artifacts.md).
- From another system that has `novafs` imported and its keys loaded, mount
  NixOS:

  ```sh
  sudo mount -i -t zfs -o zfsutil novafs/nixos0/root /mnt/nixos
  sudo mount -i -t zfs -o zfsutil novafs/nixos0/data/home /mnt/nixos/home
  ```

- `scripts/install-framework.sh` installs a fresh boot environment into a new
  `novafs/nixos0`; `scripts/verify-framework.sh` checks one.

## Other docs

- [KDE and Niri with a shared home](docs/desktop-environments.md)
- [User environment and API keys](docs/environment.md)
- [Browsers outside the VPNs](docs/novpn.md)
- [Corporate workstation](docs/corporate-workstation.md)
- [Login, unlock, root access and default boot](docs/session-and-boot.md)
- [Power management](docs/power-management.md)
- [Peripherals and printers](docs/peripherals.md)
- [Heavy builds on Mira](docs/heavy-builds.md)
- [ChatGPT](docs/chatgpt.md), [AyuGram with PLEngine](docs/ayugram-plengine.md)
