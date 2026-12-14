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

Change the version and hash in `apps/packages/yandex-browser.nix`. Its `libffmpeg.so`
must match the Chromium core. The core's major version is in the `Chrome/NNN`
string inside `opt/yandex/browser/yandex_browser`; take that entry's archive and
library path from
[`codecs_snap.json`](https://browser-resources.s3.yandex.net/linux/codecs_snap.json)
and update them together with the hash. Yandex removes old `.deb` versions from
its repository, so a rebuild after the store copy is collected needs this update.
Run `framework-apps switch` and restart the browser fully.

`nix build .#checks.x86_64-linux.novpn` tests routing and DNS in VMs.
