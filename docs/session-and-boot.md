# Login, unlock, root access and default boot

- Graphical login (Plasma Login Manager and Dux Greeter) accepts only the
  account password: `modules/plasma-login-auth.nix` and
  `hosts/framework/desktops/niri.nix`.
- The lock screen accepts the password or a fingerprint, in both KDE and Dux.
- `nix build .#checks.x86_64-linux.plasma-login-auth` tests these PAM stacks.

KWallet has an empty password on purpose: a fingerprint login cannot unlock a
password-protected wallet. ZFS encryption protects it at rest.

## Root access

`sudo` asks for a fingerprint or the password. Before handing maintenance to an
agent, open a time-boxed passwordless window, and close it afterwards:

```sh
sudo agent-root on 2h   # default 2h, at most 24h
agent-root status
sudo agent-root off     # otherwise it ends at the deadline or on reboot
```

While the window is open every process of the user has root. Opening it
snapshots the root dataset as `@agent-root-…` and keeps the newest five. The
deadline is part of the sudoers rule (`NOTAFTER`), so it holds across suspend
and without the cleanup timer. The VPN and DNS helpers keep their own narrow
rules and do not need the window.

`modules/agent-root` implements it;
`nix build .#checks.x86_64-linux.agent-root` tests it.

## Default boot

NixOS is the default boot environment through the pool property
`bootfs=novafs/nixos0/root`; change it with `zpool set bootfs=… novafs`.
