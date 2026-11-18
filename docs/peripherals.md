# Peripherals

`hosts/framework/peripherals.nix` holds the udev rules (UNI-T/Voltcraft,
POWER-Z KM003C, Ergot, thermal-cat, the Vial keyboard, IQOS ILUMA, usbmon and
probe-rs) and the printer queues. Reconnect a device to apply changed rules.

External monitor brightness uses DDC/CI through PowerDevil; enable DDC/CI in the
monitor's menu. `ddcutil detect` lists monitors.

| Queue | Transport | Defaults |
| --- | --- | --- |
| `Pantum_BM1800W` | IPP, `Pantum-38362E.local:631/ipp/print` | Default queue, A4, monochrome, one-sided |
| `Pantum_BM1800W_ManualDuplex` | JetDirect, `Pantum-38362E.local:9100` | A4, long-edge manual duplex |

`packages/pantum-bm1800w.nix` patches the vendor filter, which is stored in the
private Forgejo registry (`packages/artifacts.json`).

`packages/libcupsfilters/duplex-orientation.patch` is kept but not applied. It
fixes reversed back pages in newer libcupsfilters, whose PDF filter hard-codes
the rotation; the current Nixpkgs release is older and unaffected. When
libcupsfilters is upgraded, run `nix build .#checks.x86_64-linux.pantum-duplex`:
it fails if the reversed back pages return, and then the patch is needed.
