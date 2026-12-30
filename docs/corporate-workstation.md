# Corporate workstation

The Framework configuration leaves `hosts/framework/corporate.nix` unimported.
That optional module enables `modules/corporate`. Programs come from
pinned private Forgejo artifacts; registration secrets come from SOPS. The TPM
database and VPN profiles stay outside Git and the Nix store.

| Component | Program | Mutable state |
| --- | --- | --- |
| VKey client, provider, OpenVPN, fingerprint helper, tray | `packages/corporate.nix` | `~/.local/share/vkey-x509`, `~/.tpm2_pkcs11/tpm2_pkcs11.sqlite3`, browser NSS databases |
| Barbos VPN | User units in `/etc/systemd/user` | Private `barbos.ovpn` |
| OpenVPN privilege | `/run/wrappers/bin/vkey-openvpn` with `CAP_NET_ADMIN`, executable by `tss` | — |
| NAC | `corporate-nac` AppArmor profile and sandbox | `/var/lib/nac-agent`, `/var/cache/nac-agent`, `/var/log/nac-agent` |
| Fleet/Orbit | `corporate-orbit` AppArmor profile | `/opt/orbit` |
| Script archive | `agent-script-archive` | `/var/lib/corporate-agent-archive` |

## Daily use

```sh
systemctl --user start barbos      # corporate VPN; the tray starts with the session
systemctl --user status barbos
resolvectl status                   # corporate suffixes go to the tunnel's DNS
```

After adding a browser profile, run `vkey-runtime-setup` before opening it; it
registers the VK PKCS#11 provider. Never reinitialize an existing NSS database.
Fingerprint unlock of the TPM key is optional: `vkey-fp status`, then
`vkey-fp enable`. The PIN is never stored in the configuration.

VK's own PKCS#11 provider is used instead of `security.tpm2.pkcs11` because the
vendor payload also implements fingerprint unlock.

## DNS

The OpenVPN up hook sends only the suffixes in `/etc/openvpn/barbos-dns-domains`
(`vk.team`, `vkteam.ru`, `corp.mail.ru`, `devmail.ru`, `bid.max.ru`,
`assistant.mail.ru`) to the tunnel's DNS and sets `DefaultRoute=no`, so all
other lookups keep using Floppa. Firewalld uses loose reverse-path checking so
both tunnels coexist.

## Confinement and audit

NAC and Orbit run under enforced AppArmor profiles and systemd sandboxes. They
cannot read private homes (except NAC's read-only KDE screen-lock file), ZFS,
SOPS or signing keys, VPN configuration or other processes' environments. They
see the system and user D-Bus only through a read-only filtered proxy, and write
only to their own state, log and temp directories. Orbit's self-updated binaries
run through `nix-ld` inside that confinement.

Audit records every exec and fork of the agents, and the script listener
archives every Fleet script before it may be read. Inspect them with:

```sh
sudo agent-audit status
sudo agent-audit list
sudo agent-audit show CAPTURE_ID
sudo agent-audit commands
```

The archive has no automatic deletion.
