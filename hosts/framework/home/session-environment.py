"""Refresh desktop launch environments without restarting the session."""

import fcntl
import json
import os
from pathlib import Path
import pwd
import re
import subprocess
import sys
import tempfile


def source_file():
    return Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "environment.d/60-secrets.conf"


def runtime_dir():
    path = Path(os.environ["XDG_RUNTIME_DIR"]) / "session-environment"
    path.mkdir(mode=0o700, exist_ok=True)
    return path


def fingerprint(path):
    try:
        stat = path.stat()
        return [stat.st_ino, stat.st_size, stat.st_mtime_ns]
    except FileNotFoundError:
        return None


def variable_names(path):
    if not path.exists():
        return set()
    return set(re.findall(r"^\s*([A-Za-z_][A-Za-z0-9_]*)=", path.read_text(), re.MULTILINE))


def command(args, **kwargs):
    result = subprocess.run(args, capture_output=True, **kwargs)
    if result.returncode:
        # Command errors can contain secret values: keep them out of the journal.
        raise RuntimeError(f"{args[0]} failed (status {result.returncode})")
    return result


def manager_environment():
    return json.loads(command(["systemctl", "--user", "show-environment", "--output=json"]).stdout)


def read_state(directory):
    try:
        return json.loads((directory / "state.json").read_text())
    except FileNotFoundError:
        return {"managed": [], "active": [], "fingerprint": None}


def atomic_write(path, text):
    if path.exists() and path.read_text() == text:
        return False
    fd, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(fd, "w") as output:
            output.write(text)
        os.replace(temporary, path)
    finally:
        Path(temporary).unlink(missing_ok=True)
    return True


def kdl_string(value):
    # KDL raw strings preserve quotes, dollars, backslashes and Unicode literally.
    hashes = "#"
    while f'"{hashes}' in value:
        hashes += "#"
    return f'r{hashes}"{value}"{hashes}'


def sync():
    directory = runtime_dir()
    with (directory / "sync.lock").open("w") as lock:
        os.chmod(directory / "sync.lock", 0o600)
        fcntl.flock(lock, fcntl.LOCK_EX)
        previous = read_state(directory)
        source = source_file()
        for _ in range(3):
            version = fingerprint(source)
            active = variable_names(source)
            managed = set(previous["managed"]) | active
            # Imports (including dbus-broker activation updates) override
            # generator output. Clear them before re-reading the source file.
            if managed:
                command(["systemctl", "--user", "unset-environment", *sorted(managed)])
            # Use systemd's own environment.d parser, rather than treating data
            # as a shell script or implementing different quoting/expansion rules.
            command(["systemctl", "--user", "daemon-reload"])
            environment = manager_environment()
            if version == fingerprint(source):
                break
        else:
            raise RuntimeError("environment file kept changing during refresh")
        if active - environment.keys():
            raise RuntimeError("some variables were rejected by the environment.d parser")

        removed = managed - active
        # D-Bus has no unset API; removed entries become empty for activation.
        activation = dict(os.environ)
        activation.update({name: environment[name] if name in active else "" for name in managed})
        if managed:
            command(["dbus-update-activation-environment", *sorted(managed)], env=activation)
        # dbus-broker also forwards activation changes to the user manager.
        # Remove deleted names after that update so they do not remain empty.
        if removed:
            command(["systemctl", "--user", "unset-environment", *sorted(removed)])

        lines = ["// Generated from environment.d/60-secrets.conf; do not edit.", "environment {"]
        for name in sorted(managed):
            value = kdl_string(environment[name]) if name in active else "null"
            lines.append(f"    {name} {value}")
        lines.append("}\n")
        changed = atomic_write(directory / "niri.kdl", "\n".join(lines))
        state = {"fingerprint": version, "active": sorted(active), "managed": sorted(managed)}
        atomic_write(directory / "state.json", json.dumps(state))

        # The compositor remains running; only its spawn environment is reloaded.
        if changed and environment.get("NIRI_SOCKET") and Path(environment["NIRI_SOCKET"]).exists():
            command(["niri", "msg", "action", "load-config-file"], env={**os.environ, **environment})


def exec_command(arguments):
    directory = runtime_dir()
    for _ in range(3):
        state = read_state(directory)
        if state["fingerprint"] == fingerprint(source_file()) and (directory / "state.json").exists():
            break
        # Wait for the refresh if a launch races the file watcher.
        command(["systemctl", "--user", "start", "session-environment.service"])
    else:
        raise RuntimeError("environment file kept changing before launch")
    manager = manager_environment()
    environment = dict(os.environ)
    for name in state["managed"]:
        environment.pop(name, None)
    environment.update({name: manager[name] for name in state["active"]})
    os.execvpe(arguments[0], arguments, environment)


def configure_rio(launcher):
    import tomllib

    path = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "rio/config.toml"
    if not path.exists():
        return
    text = path.read_text()
    config = tomllib.loads(text)
    # Preserve an explicitly selected shell. The default remains the user's
    # login shell, with the refresh happening before any shell is executed.
    if "shell" not in config:
        with path.open("a") as output:
            output.write(f'\n# Refresh shared variables before starting the login shell.\n[shell]\nprogram = {json.dumps(launcher)}\nargs = ["shell"]\n')


def configure_dms(launcher):
    path = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "dms/settings.json"
    if not path.exists():
        return
    config = json.loads(path.read_text())
    # The packaged UI sets its own default prefix. Use its supported settings
    # override, retaining per-application systemd scopes and desktop IDs.
    if not config.get("launchPrefix") or config["launchPrefix"] == "systemd-run --user --scope":
        config["launchPrefix"] = f"systemd-run --user --scope {launcher} exec"
        atomic_write(path, json.dumps(config, indent=2) + "\n")


def main():
    mode, *arguments = sys.argv[1:]
    if mode == "sync":
        sync()
    elif mode == "exec" and arguments:
        exec_command(arguments)
    elif mode == "shell":
        shell = os.environ.get("SHELL") or pwd.getpwuid(os.getuid()).pw_shell
        exec_command([shell, "-l", *arguments])
    elif mode == "configure-rio" and len(arguments) == 1:
        configure_rio(arguments[0])
    elif mode == "configure-dms" and len(arguments) == 1:
        configure_dms(arguments[0])
    else:
        raise RuntimeError("expected sync, exec COMMAND, shell or configure-rio PATH")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError, ValueError, KeyError) as error:
        # Never include parsed data or subprocess output in diagnostics.
        print(f"session-environment: {type(error).__name__}: refresh or launch failed", file=sys.stderr)
        sys.exit(1)
