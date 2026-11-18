# Boot, sleep and recovery

## Firmware entries

| Entry | File | Purpose |
| --- | --- | --- |
| `zbm-rs` | `EFI/zbm-rs/zbm-rs.EFI` | Main loader: owner-signed, enforced, first in BootOrder |
| `zbm-rs (rescue)` | `EFI/zbm-rs/rescue.EFI` | Known-good unsigned rescue |
| `zbm-rs (rescue candidate)` | `EFI/zbm-rs/rescue-candidate.EFI` | A new rescue under test |

`framework-rebuild` updates only the main loader. The ZFSBootMenu entry for
Arch stays as it was.

## Using rescue

Disable Secure Boot in the firmware, pick a rescue entry in the F12 menu, then
re-enable Secure Boot after the repair. Rescue offers the loader shell and
manual pool unlocking. It can cancel a saved hibernation session but never
resumes one, and TPM-dependent services in NixOS do not work in this mode.

Keep a tested rescue copy on another physical device too: files on one ESP fail
together.

## Updating rescue

Rescue has its own pinned source (`zbm-rescue` in `flake.nix`), so ordinary
updates never touch it.

```sh
# 1. Change the revision in zbm-rescue.url, then:
nix flake update zbm-rescue
# 2. Build and install only the candidate entry:
framework-rescue-update
# 3. Boot the candidate physically. If it works, promote exactly that file:
framework-rescue-update --promote TESTED_SHA256
```

Promotion checks the candidate's hash, receipt and plan before replacing the
known-good file.

## Sleep

- Closing the lid suspends, then hibernates after 2 hours
  (`systemctl suspend-then-hibernate`). The lid is ignored when docked.
- At 5% battery UPower hibernates.
- Plain `systemctl suspend` stays ordinary suspend. To make Dux's Suspend button
  use the combined mode, set its command to `systemctl suspend-then-hibernate`.

`packages/systemd-s2h-timer.patch` works around systemd issue
[#38193](https://github.com/systemd/systemd/issues/38193): the RTC alarm could
wake the laptop a fraction of a second before systemd's deadline, which systemd
took for a manual wake, so the laptop never hibernated. The patch waits up to one
second for the real timer event.

To test the timed transition, shorten the delay until the next reboot:

```sh
sudo install -d /run/systemd/sleep.conf.d
printf '[Sleep]\nHibernateDelaySec=2min\n' | sudo tee /run/systemd/sleep.conf.d/99-s2h-test.conf
systemctl suspend-then-hibernate
# afterwards:
sudo rm /run/systemd/sleep.conf.d/99-s2h-test.conf
```

## Checking a boot

```sh
cat /sys/kernel/security/lockdown        # expect [integrity]
sysctl kernel.kexec_load_disabled         # expect 1
journalctl -b -u zbm-resume.service      # resume gate in the initrd
journalctl -b -u systemd-hibernate.service -u systemd-suspend-then-hibernate.service
```

A successful resume keeps `/proc/sys/kernel/random/boot_id` unchanged and logs
`Restored authenticated NULL-primary context`. Never clear or reprovision the TPM
while debugging.
