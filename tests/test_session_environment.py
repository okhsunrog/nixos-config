import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("session_environment", sys.argv.pop(1))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class SessionEnvironmentTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.source = self.root / "60-secrets.conf"
        self.runtime = self.root / "runtime"
        self.runtime.mkdir()
        self.addCleanup(patch.stopall)
        patch.object(module, "source_file", return_value=self.source).start()
        patch.object(module, "runtime_dir", return_value=self.runtime).start()
        self.manager = {}
        patch.object(module, "manager_environment", side_effect=lambda: self.manager.copy()).start()
        self.commands = []
        patch.object(module, "command", side_effect=self.command).start()

    def command(self, arguments, **kwargs):
        self.commands.append((arguments, kwargs))
        return subprocess.CompletedProcess(arguments, 0, b"", b"")

    def test_update_and_remove_without_executing_the_file(self):
        self.source.write_text('TEST_KEY="ignored by the test"\n')
        self.manager = {"TEST_KEY": 'quotes "# and \\slashes $HOME; Unicode: привет'}
        module.sync()
        state = module.read_state(self.runtime)
        self.assertEqual(state["active"], ["TEST_KEY"])
        include = self.runtime / "niri.kdl"
        self.assertEqual(include.stat().st_mode & 0o777, 0o600)
        self.assertIn(module.kdl_string(self.manager["TEST_KEY"]), include.read_text())
        subprocess.run(["niri", "validate", "-c", str(include)], check=True, capture_output=True)

        # Editing or removing a variable changes what future processes receive.
        self.source.write_text("NEW_KEY=updated\n")
        self.manager = {"NEW_KEY": "updated"}
        module.sync()
        self.assertIn("TEST_KEY null", include.read_text())
        self.assertIn("NEW_KEY", include.read_text())
        self.assertIn((["systemctl", "--user", "unset-environment", "TEST_KEY"], {}), self.commands)
        activation = [kwargs["env"] for args, kwargs in self.commands if args[0] == "dbus-update-activation-environment"][-1]
        self.assertEqual(activation["TEST_KEY"], "")
        self.assertEqual(activation["NEW_KEY"], "updated")

        with patch.dict(os.environ, {"TEST_KEY": "stale", "UNCHANGED": "keep"}), patch.object(module.os, "execvpe") as execute:
            module.exec_command(["sh", "-c", "true"])
        arguments = execute.call_args.args
        self.assertEqual(arguments[:2], ("sh", ["sh", "-c", "true"]))
        self.assertNotIn("TEST_KEY", arguments[2])
        self.assertEqual(arguments[2]["NEW_KEY"], "updated")
        self.assertEqual(arguments[2]["UNCHANGED"], "keep")

    def test_launch_waits_for_a_pending_file_refresh(self):
        self.source.write_text("TEST_KEY=fresh\n")
        self.manager = {"TEST_KEY": "fresh"}

        def start(arguments, **kwargs):
            if arguments == ["systemctl", "--user", "start", "session-environment.service"]:
                module.atomic_write(self.runtime / "state.json", json.dumps({
                    "fingerprint": module.fingerprint(self.source), "active": ["TEST_KEY"], "managed": ["TEST_KEY"]
                }))
            return self.command(arguments, **kwargs)

        with patch.object(module, "command", side_effect=start), patch.object(module.os, "execvpe") as execute:
            module.exec_command(["sh", "-c", "true"])
        self.assertEqual(execute.call_args.args[2]["TEST_KEY"], "fresh")

    def test_changed_values_replace_old_activation_imports(self):
        self.source.write_text("TEST_KEY=changed\n")
        self.manager = {"TEST_KEY": "stale-import"}

        def systemd(arguments, **kwargs):
            if arguments[:3] == ["systemctl", "--user", "unset-environment"]:
                for name in arguments[3:]:
                    self.manager.pop(name, None)
            elif arguments == ["systemctl", "--user", "daemon-reload"]:
                # Like the real manager, existing imports outrank the generator.
                self.manager.setdefault("TEST_KEY", "changed")
            elif arguments[0] == "dbus-update-activation-environment":
                self.manager.update({name: kwargs["env"][name] for name in arguments[1:]})
            return self.command(arguments, **kwargs)

        with patch.object(module, "command", side_effect=systemd):
            module.sync()
        self.assertEqual(self.manager["TEST_KEY"], "changed")
        self.assertIn(module.kdl_string("changed"), (self.runtime / "niri.kdl").read_text())

    def test_rejected_assignments_keep_the_previous_compositor_config(self):
        self.source.write_text("TEST_KEY=value\n")
        module.atomic_write(self.runtime / "niri.kdl", "environment {}\n")
        with self.assertRaises(RuntimeError):
            module.sync()
        self.assertEqual((self.runtime / "niri.kdl").read_text(), "environment {}\n")


if __name__ == "__main__":
    unittest.main()
