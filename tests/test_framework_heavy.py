import importlib.util
import sys
import unittest

spec = importlib.util.spec_from_file_location("framework_heavy", sys.argv.pop(1))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

HASH = "a" * 32


def derivation(name):
    return f"/nix/store/{HASH}-{name}.drv"


class FrameworkHeavyTests(unittest.TestCase):
    def test_long_compilations_are_heavy(self):
        for name in (
            "linux-7.3.7",
            "linux-7.3.7-modules",
            "zfs-kernel-2.4.5-7.3.7",
            "zbm-insyde-efivarfs-0.1.0",
            "systemd-262.2",
            "ayugram-desktop-unwrapped-7.2.9-plengine",
            "floppa-client-deps-0",
            "arctern-frontend-0.0.0",
            "niri-fcbc971",
            "rio-0.5.28-main-11711ecb",
            "zed-editor-1.31.0",
            "libreoffice-26.8.2",
            "webkitgtk-2.54.2",
            "orca-slicer-2.5.3",
            "dms-shell-2.1.2+date=2026-11-08_43255a4",
            "dux-files-2.1.2",
            "zbm-rs-0.1.0",
            "zfs-user-2.4.5",
        ):
            self.assertTrue(module.is_heavy(derivation(name)), name)

    def test_local_derivations_are_not_heavy(self):
        # These depend on the signed modules, on secrets or are configuration.
        for name in (
            "linux-7.3.7-modules-shrunk",
            "initrd-linux-7.3.7",
            "kernel-modules",
            "linux-firmware-20261124",
            "linux-headers-7.3",
            "systemd-minimal-262.2",
            "niri-dms-binds.kdl",
            "dms-greeter-session",
            "zbm-rs-efi-host-only",
            "zbm-rs-nixos-installer",
            "unit-floppa-vpn.service",
            "framework-apps",
            "yandex-private",
            "nixos-system-nova-nixos-27.05",
        ):
            self.assertFalse(module.is_heavy(derivation(name)), name)

    def test_dry_run_lists_only_derivations_to_build(self):
        kernel, shell = derivation("linux-7.3.7"), derivation("dms-shell-2.1.2")
        text = f"""these 2 derivations will be built:
  {kernel}
  {shell}
these 3 paths will be fetched (1.2 MiB download, 4.5 MiB unpacked):
  /nix/store/{HASH}-glibc-2.44
  /nix/store/{HASH}-not-built.drv
"""
        self.assertEqual(module.parse_dry_run(text), [kernel, shell])
        self.assertEqual(module.parse_dry_run(f"this derivation will be built:\n  {kernel}\n"), [kernel])
        self.assertEqual(module.parse_dry_run(""), [])


if __name__ == "__main__":
    unittest.main()
