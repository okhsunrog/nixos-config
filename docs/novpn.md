# Browsers outside the VPNs

`modules/novpn` lets selected browsers bypass both Floppa and the corporate VPN.

- `novpn-ff` starts the Firefox `novpn` profile.
- `novpn-yandex` starts Yandex Browser with its own profile
  (`~/.config/yandex-browser-novpn`). The Yandex desktop entry uses it.

## How it works

Processes in `novpn.slice` get the socket mark `0xca6c`. Policy rules route
marked traffic through table 51821, which holds only the physical default route
and its LAN prefixes. With no physical default the table is unreachable, so
traffic never falls back into a VPN. A NetworkManager dispatcher refreshes the
table on link, DHCP and VPN events.

DNS must bypass the VPN too. Firefox uses DoH only (`network.trr.mode = 3`).
Yandex gets a private `/etc/resolv.conf` with the uplink's DNS servers from
`/run/novpn/resolv.conf`; without uplink DNS it gets an unreachable resolver
instead of the VPN's.

## Updating Yandex

Change the version and hash in `packages/yandex-browser.nix`. Its `libffmpeg.so`
must match the Chromium core: check the core version in Yandex's `update-ffmpeg`
script and update the codec archive and its hash from
[`codecs_snap.json`](https://browser-resources.s3.yandex.net/linux/codecs_snap.json)
together. Restart the browser fully after updating.

`nix build .#checks.x86_64-linux.novpn` tests routing and DNS in VMs.
