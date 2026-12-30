"""Disposable signatures and failure tests; no host keys or TPM are accessed."""

import hashlib
import importlib.util
import json
import lzma
import os
import shutil
import struct
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

spec = importlib.util.spec_from_file_location(
    "signing", os.environ["FRAMEWORK_SIGNING_SCRIPT"]
)
signing = importlib.util.module_from_spec(spec)
spec.loader.exec_module(signing)
publisher_spec = importlib.util.spec_from_file_location(
    "publisher", os.environ["SIGNING_PUBLISHER"]
)
publisher = importlib.util.module_from_spec(publisher_spec)
publisher_spec.loader.exec_module(publisher)


class ModuleSigning(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.key, self.cert = self.root / "fixture.key", self.root / "fixture.pem"
        signing.command(
            [
                "openssl",
                "req",
                "-new",
                "-x509",
                "-newkey",
                "rsa:2048",
                "-nodes",
                "-days",
                "1",
                "-subj",
                "/CN=disposable-test",
                "-keyout",
                self.key,
                "-out",
                self.cert,
            ]
        )
        self.certificate_hash = hashlib.sha256(
            publisher.public_der(self.cert)
        ).hexdigest()
        self.source, self.signed = self.root / "unsigned", self.root / "signed"
        self.source.mkdir()
        self.signed.mkdir()
        self.plan = {
            "version": 1,
            "kernel": "/nix/store/test-kernel",
            "module_version": "test",
            "unsigned": str(self.source),
            "certificate": str(self.cert),
            "signer": str(
                Path(os.environ["SIGNING_PUBLISHER"]).with_name("sign-module-tree.py")
            ),
        }
        self.manifest = {
            "version": 1,
            "kernel_store_path": self.plan["kernel"],
            "module_version": "test",
            "certificate_sha256": self.certificate_hash,
            "signed_modules": 2,
        }
        # Only signature framing is exercised here, not kernel ELF loading.
        payload = b"disposable-module-payload"
        raw = self.root / "raw"
        raw.write_bytes(payload)
        signature = signing.command(
            [
                "openssl",
                "cms",
                "-sign",
                "-binary",
                "-noattr",
                "-nocerts",
                "-outform",
                "DER",
                "-signer",
                self.cert,
                "-inkey",
                self.key,
                "-in",
                raw,
            ]
        )
        signed = (
            payload
            + signature
            + bytes([0, 0, 2, 0, 0, 0, 0, 0])
            + struct.pack(">I", len(signature))
            + b"~Module signature appended~\n"
        )
        for name in ("probe.ko", "compressed.ko.xz"):
            old, new = signed, payload
            if name.endswith(".xz"):
                old, new = lzma.compress(old), lzma.compress(new)
            (self.source / name).write_bytes(new)
            (self.signed / name).write_bytes(old)
        for directory in (self.source, self.signed):
            (directory / "modules.dep").write_text("test dependency metadata\n")
        (self.signed / signing.MANIFEST).write_text(json.dumps(self.manifest))

    def adopts(self):
        return signing.can_adopt(
            self.signed, self.plan, self.certificate_hash, publisher, self.root
        )

    def test_adopt_requires_real_signatures_and_identical_payloads(self):
        self.assertTrue(self.adopts())
        (self.source / "probe.ko").write_bytes(b"changed module, same kernel ABI")
        self.assertFalse(self.adopts())

    def test_bad_signature_is_not_adopted(self):
        data = bytearray((self.signed / "probe.ko").read_bytes())
        data[-100] ^= 1
        (self.signed / "probe.ko").write_bytes(data)
        self.assertFalse(self.adopts())

    def test_missing_module_or_changed_metadata_is_not_adopted(self):
        (self.signed / "probe.ko").unlink()
        self.assertFalse(self.adopts())
        (self.source / "probe.ko").unlink()
        (self.signed / "modules.dep").write_text("changed")
        self.assertFalse(self.adopts())

    def test_cache_identity_tracks_source_and_trust(self):
        current = signing.identity(self.plan)
        self.assertEqual(
            current, signing.identity(dict(reversed(list(self.plan.items()))))
        )
        self.assertNotEqual(
            current, signing.identity(self.plan | {"unsigned": "new-source"})
        )
        self.assertNotEqual(
            current, signing.identity(self.plan | {"certificate": "new-trust"})
        )

    def test_unsigned_input_plan_outside_store_is_rejected(self):
        plan = self.root / "plan.json"
        plan.write_text(json.dumps(self.plan))
        with self.assertRaisesRegex(ValueError, "/nix/store"):
            signing.load_plan(plan)

    def test_runtime_certificate_must_match_kernel_trust(self):
        other = self.root / "other.pem"
        signing.command(
            [
                "openssl",
                "req",
                "-new",
                "-x509",
                "-key",
                self.key,
                "-days",
                "1",
                "-subj",
                "/CN=other-trust",
                "-out",
                other,
            ]
        )
        with self.assertRaisesRegex(ValueError, "kernel's public trust"):
            signing.prepare(self.plan, self.root, self.root / "public", self.key, other)

    def test_publish_replaces_real_directory_without_leaving_old_copies(self):
        target = self.root / "public"
        target.mkdir()
        (target / signing.MANIFEST).write_text("{}")
        (target / "old").write_text("old")
        signing.publish(self.signed, target)
        self.assertTrue((target / "probe.ko").exists())
        self.assertFalse((target / "old").exists())
        self.assertFalse(list(self.root.glob(".framework-modules-*")))

    def test_failed_publish_preserves_previous_input(self):
        target = self.root / "public"
        target.mkdir()
        (target / signing.MANIFEST).write_text("{}")
        (target / "old").write_text("old")
        with (
            patch.object(
                signing, "exchange", side_effect=OSError("disposable failure")
            ),
            self.assertRaises(OSError),
        ):
            signing.publish(self.signed, target)
        self.assertEqual((target / "old").read_text(), "old")
        self.assertFalse(list(self.root.glob(".framework-modules-*")))


class RebuildStages(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        (self.root / "scripts").mkdir()
        (self.root / "bin").mkdir()
        runner = Path(
            os.environ.get(
                "FRAMEWORK_REBUILD_SCRIPT",
                str(
                    Path(os.environ["FRAMEWORK_SIGNING_SCRIPT"]).with_name(
                        "rebuild-framework.sh"
                    )
                ),
            )
        )
        # The disposable fixture models NixOS even inside the build sandbox.
        (self.root / "NIXOS").touch()
        (self.root / "scripts/rebuild-framework.sh").write_text(
            runner.read_text()
            .replace("/etc/NIXOS", str(self.root / "NIXOS"))
            .replace("/run/current-system/sw/bin/uv", str(self.root / "bin/uv"))
        )
        self.write(
            "scripts/sign-framework-modules.sh",
            'echo sign >> "$REBUILD_LOG"; exit "${FAIL_SIGN:-0}"',
        )
        self.write(
            "scripts/prepare-framework-loader.sh",
            'echo prepare-efi >> "$REBUILD_LOG"; exit "${FAIL_EFI_SIGN:-0}"',
        )
        self.write("bin/sudo", 'exec "$@"')
        self.write("bin/uv", '''
if [[ $* == *framework-heavy.py* ]]; then
    echo "heavy $*" >> "$REBUILD_LOG"
    exit "${FAIL_HEAVY:-0}"
fi
echo "preflight $*" >> "$REBUILD_LOG"
if [[ $* == *system/etc/framework-environments.json* ]]; then
    exit "${FAIL_FINAL_PREFLIGHT:-${FAIL_PREFLIGHT:-0}}"
fi
exit "${FAIL_PREFLIGHT:-0}"
''')
        self.write("bin/jq", '''
args=("$@")
if [[ ${args[-1]} == /run/current-system/etc/framework-environments.json ]]; then
    args[-1]=$REBUILD_ACTIVE_MANIFEST
fi
exec "$REAL_JQ" "${args[@]}"
''')
        self.write("bin/readlink", '''
args=("$@")
if [[ ${args[-1]} == /nix/var/nix/profiles/system ]]; then
    args[-1]=$REBUILD_PROFILE
fi
exec "$REAL_READLINK" "${args[@]}"
''')
        self.write("bin/nix-env", '''
echo "nix-env $*" >> "$REBUILD_LOG"
ln -sfn "${!#}" "$REBUILD_PROFILE"
''')
        (self.root / "parent-system/bin").mkdir(parents=True)
        (self.root / "parent-system/etc").mkdir()
        (self.root / "parent-system/specialisation").mkdir()
        (self.root / "niri-system/bin").mkdir(parents=True)
        (self.root / "niri-system/etc").mkdir()
        (self.root / "parent-system/specialisation/niri").symlink_to(self.root / "niri-system")
        self.write("parent-system/bin/switch-to-configuration", '''
echo "parent $*" >> "$REBUILD_LOG"
if [[ $1 == dry-activate ]]; then exit "${FAIL_DRY_ACTIVATE:-0}"; fi
exit "${FAIL_PARENT_ACTIVATE:-0}"
''')
        self.write("niri-system/bin/switch-to-configuration", '''
echo "niri $*" >> "$REBUILD_LOG"
if [[ $1 == dry-activate ]]; then exit "${FAIL_DRY_ACTIVATE:-0}"; fi
exit "${FAIL_CHILD_ACTIVATE:-0}"
''')
        self.write(
            "bin/nix",
            """
echo "nix $*" >> "$REBUILD_LOG"
if [[ $1 == eval && $2 == --raw && $3 == *.drvPath ]]; then
    echo "${3%.drvPath}.drv"
elif [[ $1 == build ]]; then
    if [[ $2 == *frameworkEnvironments.drv^out ]]; then
        if [[ $2 == *specialisation* ]]; then
            exit_status=${FAIL_SPECIALISATION:-0}
            if [[ $exit_status != 0 ]]; then exit "$exit_status"; fi
            ln -sfn "$PWD/niri-system/etc/framework-environments.json" result-environments
        else
            ln -sfn "$PWD/parent-system/etc/framework-environments.json" result-environments
        fi
    elif [[ $2 == *frameworkModuleSigningPlan.drv^out ]]; then
        ln -sfn "$PWD/plan" result-module-signing
    elif [[ $2 == *frameworkEfiPlan.drv^out ]]; then
        ln -sfn "$PWD/plan" result-efi-plan
        exit "${FAIL_EFI_BUILD:-0}"
    elif [[ $2 == *system.build.toplevel.drv^out ]]; then
        if [[ ${FAIL_BUILD:-0} != 0 ]]; then exit "$FAIL_BUILD"; fi
        ln -sfn "$PWD/parent-system" result-framework
    else
        echo "Unexpected build target $2" >&2
        exit 1
    fi
fi
""",
        )
        (self.root / "plan").write_text("disposable plan")
        for name, current in (("parent-system", "kde"), ("niri-system", "niri")):
            (self.root / name / "etc/framework-environments.json").write_text(json.dumps({"current": current}))
        (self.root / "active.json").write_text(json.dumps({"current": "niri"}))
        (self.root / "old-system").mkdir()
        (self.root / "profile").symlink_to(self.root / "old-system")
        self.env = os.environ | {
            "PATH": str(self.root / "bin") + os.pathsep + os.environ["PATH"],
            "REBUILD_LOG": str(self.root / "log"),
            "REBUILD_ACTIVE_MANIFEST": str(self.root / "active.json"),
            "REBUILD_PROFILE": str(self.root / "profile"),
            "REAL_JQ": shutil.which("jq"),
            "REAL_READLINK": shutil.which("readlink"),
        }

    def write(self, name, body):
        file = self.root / name
        file.write_text(f"#!{shutil.which('bash')}\nset -euo pipefail\n" + body + "\n")
        file.chmod(0o755)

    def run_stage(self, action="build", **environment):
        return subprocess.run(
            ["bash", self.root / "scripts/rebuild-framework.sh", action],
            cwd=self.root,
            env=self.env | environment,
            capture_output=True,
            check=False,
        )

    def test_missing_heavy_build_stops_before_local_build_and_signing(self):
        result = self.run_stage("boot", FAIL_HEAVY="47")
        self.assertEqual(result.returncode, 47)
        log = (self.root / "log").read_text()
        self.assertIn("frameworkEnvironments.drv\n", log)
        self.assertNotIn("nix build", log)
        self.assertNotIn("sign\n", log)
        self.assertNotIn("nix-env", log)

    def test_preflight_failure_prevents_signing_and_publication(self):
        result = self.run_stage(FAIL_PREFLIGHT="46")
        self.assertEqual(result.returncode, 46)
        log = (self.root / "log").read_text()
        self.assertNotIn("sign\n", log)
        self.assertNotIn("flake update", log)
        self.assertNotIn("system.build.toplevel", log)

    def test_signing_failure_prevents_lock_refresh_and_system_build(self):
        result = self.run_stage(FAIL_SIGN="42")
        self.assertEqual(result.returncode, 42)
        log = (self.root / "log").read_text()
        self.assertIn("sign\n", log)
        self.assertNotIn("flake update", log)
        self.assertNotIn("system.build.toplevel", log)

    def test_failed_system_build_never_installs(self):
        result = self.run_stage(FAIL_BUILD="43")
        self.assertEqual(result.returncode, 43)
        log = (self.root / "log").read_text()
        self.assertIn("flake update signed-modules", log)
        self.assertIn("system.build.toplevel", log)
        self.assertNotIn("switch-to-configuration", log)
        self.assertNotIn("nix-env", log)

    def test_failed_efi_build_prevents_preparation_and_system_build(self):
        result = self.run_stage(FAIL_EFI_BUILD="44")
        self.assertEqual(result.returncode, 44)
        log = (self.root / "log").read_text()
        self.assertNotIn("prepare-efi", log)
        self.assertNotIn("system.build.toplevel", log)
        self.assertNotIn("switch-to-configuration", log)

    def test_failed_efi_signing_prevents_system_build(self):
        result = self.run_stage(FAIL_EFI_SIGN="45")
        self.assertEqual(result.returncode, 45)
        log = (self.root / "log").read_text()
        self.assertIn("prepare-efi", log)
        self.assertNotIn("system.build.toplevel", log)
        self.assertNotIn("switch-to-configuration", log)

    def test_niri_switch_keeps_parent_profile_and_activates_niri(self):
        result = self.run_stage("switch")
        self.assertEqual(result.returncode, 0, result.stderr.decode())
        log = (self.root / "log").read_text()
        self.assertIn('specialisation."niri".configuration.system.build.frameworkEnvironments', log)
        preflights = [line for line in log.splitlines() if line.startswith("preflight ")]
        self.assertEqual(len(preflights), 2)
        self.assertTrue(all("niri-system/etc/framework-environments.json" in line for line in preflights))
        self.assertIn("niri dry-activate\n", log)
        self.assertIn("parent boot\nniri test\n", log)
        self.assertNotIn("parent switch", log)
        self.assertEqual((self.root / "profile").resolve(), self.root / "parent-system")

    def test_kde_switch_activates_parent(self):
        (self.root / "active.json").write_text(json.dumps({"current": "kde"}))
        result = self.run_stage("switch")
        self.assertEqual(result.returncode, 0, result.stderr.decode())
        log = (self.root / "log").read_text()
        self.assertNotIn("specialisation", log)
        self.assertIn("parent dry-activate\n", log)
        self.assertIn("parent switch\n", log)
        self.assertNotIn("niri test", log)

    def test_boot_and_build_do_not_depend_on_running_desktop(self):
        (self.root / "active.json").unlink()
        for action in ("boot", "build"):
            with self.subTest(action=action):
                result = self.run_stage(action)
                self.assertEqual(result.returncode, 0, result.stderr.decode())
        log = (self.root / "log").read_text()
        self.assertNotIn("specialisation", log)
        self.assertNotIn("dry-activate", log)
        self.assertIn("parent boot\n", log)

    def test_missing_or_invalid_desktop_never_installs(self):
        for data in ({}, {"current": "../kde"}):
            with self.subTest(data=data):
                (self.root / "active.json").write_text(json.dumps(data))
                result = self.run_stage("switch")
                self.assertNotEqual(result.returncode, 0)
        log = (self.root / "log").read_text()
        self.assertNotIn("sign\n", log)
        self.assertNotIn("nix-env", log)

    def test_missing_specialisation_never_falls_back_to_parent(self):
        result = self.run_stage("switch", FAIL_SPECIALISATION="48")
        self.assertEqual(result.returncode, 48)
        log = (self.root / "log").read_text()
        self.assertNotIn("sign\n", log)
        self.assertNotIn("nix-env", log)

    def test_final_preflight_failure_never_changes_profile(self):
        result = self.run_stage("switch", FAIL_FINAL_PREFLIGHT="49")
        self.assertEqual(result.returncode, 49)
        log = (self.root / "log").read_text()
        self.assertNotIn("nix-env", log)

    def test_dry_activate_failure_never_changes_profile(self):
        result = self.run_stage("switch", FAIL_DRY_ACTIVATE="50")
        self.assertEqual(result.returncode, 50)
        self.assertEqual((self.root / "profile").resolve(), self.root / "old-system")

    def test_boot_install_failure_restores_profile_without_activating_child(self):
        result = self.run_stage("switch", FAIL_PARENT_ACTIVATE="51")
        self.assertNotEqual(result.returncode, 0)
        log = (self.root / "log").read_text()
        self.assertIn("parent boot\n", log)
        self.assertNotIn("niri test", log)
        self.assertEqual((self.root / "profile").resolve(), self.root / "old-system")

    def test_child_activation_failure_restores_parent_profile_pointer(self):
        result = self.run_stage("switch", FAIL_CHILD_ACTIVATE="52")
        self.assertNotEqual(result.returncode, 0)
        log = (self.root / "log").read_text()
        self.assertIn("parent boot\nniri test\n", log)
        self.assertEqual((self.root / "profile").resolve(), self.root / "old-system")


if __name__ == "__main__":
    unittest.main()
