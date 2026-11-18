# Power management

`hosts/framework/power.nix` uses TuneD with tuned-ppd instead of
power-profiles-daemon, plus thermald with the firmware's DPTF data. KDE's power
profiles map to TuneD profiles:

| KDE profile | AC | Battery |
| --- | --- | --- |
| Power Saver | powersave | powersave |
| Balanced | balanced | balanced-battery |
| Performance | throughput-performance | throughput-performance |

The firmware supports only s2idle, so there is no `mem_sleep_default=deep`.
Sleep and hibernation are described in [boot and recovery](boot-recovery.md).

```sh
systemctl status tuned tuned-ppd thermald
tuned-adm active
```

`tuned-adm verify` reports mismatches on this Intel P-state CPU (`boost` and
the EPP name under the performance governor) even when settings apply; they are
TuneD's verification bugs, not misconfiguration.
