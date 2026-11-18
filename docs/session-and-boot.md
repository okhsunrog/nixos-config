# Login, unlock and default boot

- Graphical login (Plasma Login Manager and Dux Greeter) accepts only the
  account password: `modules/plasma-login-auth.nix` and
  `hosts/framework/desktops/niri.nix`.
- The lock screen accepts the password or a fingerprint, in both KDE and Dux.
- `nix build .#checks.x86_64-linux.plasma-login-auth` tests these PAM stacks.

KWallet has an empty password on purpose: a fingerprint login cannot unlock a
password-protected wallet. ZFS encryption protects it at rest.

NixOS is the default boot environment through the pool property
`bootfs=novafs/nixos0/root`; change it with `zpool set bootfs=… novafs`.
