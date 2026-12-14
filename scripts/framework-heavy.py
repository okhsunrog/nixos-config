"""Build long compilations on the build server instead of on this laptop.

The laptop evaluates the configuration and sends the derivations, so the server
needs no flake inputs or secrets and builds exactly what this system will use.
See docs/heavy-builds.md.
"""

import argparse
import json
import os
import re
import shlex
import subprocess
import sys
import time
from pathlib import Path

sys.dont_write_bytecode = True
REPO = Path(__file__).resolve().parent.parent
HOST = os.environ.get("FRAMEWORK_HEAVY_HOST", "root@10.77.77.100")
STORE = f"ssh-ng://{HOST}"
UNIT = "framework-heavy"
ROOTS = "/var/lib/framework-heavy/roots"
SSH = ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8", HOST]
LIMITS = "-p Nice=10 -p CPUWeight=20 -p IOWeight=20 -p MemoryHigh=16G -p MemoryMax=22G"

# Derivation names that compile for a long time and are in no public cache.
# Everything else that is missing is built here, as before.
HEAVY = (
    r"linux-[0-9.]+(-modules)?",
    r"zfs-kernel-.*",
    r"zbm-insyde-efivarfs-.*",
    r"systemd-[0-9.]+",
    r"ayugram-.*",
    r"floppa-.*",
    r"arctern-.*",
    r"niri-[0-9a-f]+",
    r"rio-[0-9].*",
    r"(zed-editor|libreoffice(-unwrapped)?|webkitgtk|qtwebengine|chromium|llvm|rustc)-[0-9].*",
    r"orca-slicer(-unwrapped)?-[0-9].*",
    r"(dms-shell|dms-greeter|dux-files|dankcalendar|dsearch|dgop)-[0-9].*",
    r"zbm-rs-[0-9.]+",
    r"zfs-user-.*",
    r"eudev-.*",
)

# The assertions compare the kernel with the signed module input, which is stale
# until a new kernel has been built and signed. They do not change derivations.
ROOTS_EXPRESSION = """
system:
let
  unchecked = system.extendModules {
    modules = [ ({ lib, ... }: { assertions = lib.mkForce [ ]; }) ];
  };
  build = unchecked.config.system.build;
in
map (package: builtins.unsafeDiscardStringContext package.drvPath) [
  build.toplevel
  build.frameworkModuleSigningPlan
  build.frameworkEfiPlan
]
"""


def fail(message):
    print(message, file=sys.stderr)
    raise SystemExit(1)


def run(arguments, **kwargs):
    result = subprocess.run(arguments, capture_output=True, text=True, check=False, **kwargs)
    if result.returncode:
        fail(result.stderr.strip() or f"{arguments[0]} failed")
    return result.stdout


def name(derivation):
    return Path(derivation).name[33:].removesuffix(".drv")


def is_heavy(derivation):
    return any(re.fullmatch(pattern, name(derivation)) for pattern in HEAVY)


def parse_dry_run(text):
    """Return the derivations that `nix build --dry-run` says it would build."""
    derivations, listing = [], False
    for line in text.splitlines():
        if re.fullmatch(r"th(is|ese \d+) derivations? will be built:", line.strip()):
            listing = True
        elif listing and (match := re.fullmatch(r"\s+(/nix/store/\S+\.drv)", line)):
            derivations.append(match.group(1))
        else:
            listing = False
    return derivations


def build_roots(nix_options):
    if os.environ.get("FRAMEWORK_HEAVY_APPS") == "1":
        return [run(["nix", "eval", "--raw", f"path:{REPO}/apps#framework-apps.drvPath", *nix_options]).strip()]
    expression = [f"{REPO}#nixosConfigurations.framework", "--apply", ROOTS_EXPRESSION]
    return json.loads(run(["nix", "eval", "--json", *expression, *nix_options]))


def outputs(derivation):
    return run(["nix-store", "--query", "--outputs", derivation]).split()


def on_server(paths):
    """Return which of the paths the build server has, or None if it is unreachable."""
    script = "".join(
        f"nix-store --check-validity {shlex.quote(path)} 2>/dev/null && echo {shlex.quote(path)}\n"
        for path in paths
    )
    # The login shell may not be POSIX; ssh itself exits with 255 when it cannot connect.
    result = subprocess.run(
        [*SSH, "sh", "-s"], input=script + "true\n", capture_output=True, text=True, check=False
    )
    return None if result.returncode == 255 else set(result.stdout.split())


def survey(roots):
    """Map each heavy derivation that these roots still need built to its missing outputs."""
    planned = subprocess.run(
        ["nix", "build", "--dry-run", *(f"{root}^*" for root in roots)],
        capture_output=True,
        text=True,
        check=False,
    )
    if planned.returncode:
        fail(planned.stderr.strip())
    missing = {}
    for derivation in parse_dry_run(planned.stderr):
        if is_heavy(derivation):
            missing[derivation] = [path for path in outputs(derivation) if not Path(path).exists()]
    available = on_server([path for paths in missing.values() for path in paths]) if missing else set()
    return missing, available


def fetch(paths):
    print(f"Fetching {len(paths)} built outputs from {HOST}")
    run(["nix", "copy", "--from", STORE, *paths])


def running():
    return subprocess.run([*SSH, "systemctl", "is-active", "--quiet", UNIT], check=False).returncode == 0


def describe(missing, available):
    for derivation, paths in missing.items():
        if available is None:
            state = "not built here"
        elif set(paths) <= available:
            state = "built on the server, not fetched"
        else:
            state = "not built"
        print(f"  {name(derivation)}: {state}")


def status(options):
    missing, available = survey(build_roots(options.nix_options))
    if not missing:
        print("No heavy package has to be built.")
        return 0
    describe(missing, available)
    if available is None:
        print(f"The build server {HOST} is unreachable.")
    elif running():
        print("A build is running on the server; follow it with `framework-heavy log`.")
    return 0


def build(options):
    missing, available = survey(build_roots(options.nix_options))
    if available is None:
        fail(f"The build server {HOST} is unreachable.")
    pending = [derivation for derivation, paths in missing.items() if not set(paths) <= available]
    if not pending:
        print("The server has every heavy package; run `framework-heavy fetch` or rebuild.")
        return 0
    if running():
        fail("A build is already running on the server; follow it with `framework-heavy log`.")
    print(f"Sending {len(pending)} derivations to {HOST}:")
    for derivation in pending:
        print(f"  {name(derivation)}")
    run(["nix", "copy", "--derivation", "--to", STORE, *pending])
    roots = f"{ROOTS}/{time.strftime('%Y%m%d-%H%M%S')}"
    installables = " ".join(shlex.quote(f"{derivation}^*") for derivation in pending)
    # The out-links keep the three newest result sets alive on the server. Root
    # builds in its own process, not in nix-daemon, so the unit carries the
    # limits that let the server's other services keep working.
    script = f"""set -eu
mkdir -p {roots}
ls -1d {ROOTS}/*/ | sort | head -n -3 | xargs -r rm -rf --
systemd-run --quiet --collect --unit={UNIT} --description='Heavy builds for the Framework laptop' \\
    --setenv=HOME=/root {LIMITS} \\
    nix build --keep-going --print-build-logs --out-link {roots}/result {installables}
"""
    run([*SSH, "sh", "-s"], input=script)
    print("Started. Follow with `framework-heavy log`; the build survives this laptop sleeping.")
    return 0


def log(options):
    follow = ["--follow"] if options.follow else []
    os.execvp("ssh", ["ssh", "-t", HOST, "journalctl", "--unit", UNIT, "--lines", "40", *follow])


def fetch_command(options):
    missing, available = survey(build_roots(options.nix_options))
    paths = [path for paths in missing.values() for path in paths if path in (available or ())]
    if paths:
        fetch(paths)
    else:
        print("Nothing to fetch.")
    return 0


def check(options):
    """Fetch what the server has built; fail if a heavy package would be built here."""
    missing, available = survey(options.derivations)
    paths = [path for paths in missing.values() for path in paths if path in (available or ())]
    if paths:
        fetch(paths)
    left = {
        derivation: paths
        for derivation, paths in missing.items()
        if any(not Path(path).exists() for path in paths)
    }
    if not left:
        return 0
    print("These heavy packages are not built yet:", file=sys.stderr)
    for derivation in left:
        print(f"  {name(derivation)}", file=sys.stderr)
    if available is None:
        print(f"The build server {HOST} is unreachable.", file=sys.stderr)
    if os.environ.get("FRAMEWORK_HEAVY_APPS") == "1":
        return 1
    print(
        "Run `framework-heavy build` and rebuild when it has finished, or pass\n"
        "--heavy-local to framework-rebuild to compile them on this laptop.",
        file=sys.stderr,
    )
    return 1


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    commands = parser.add_subparsers(dest="command", required=True)
    for command, function in (("status", status), ("build", build), ("fetch", fetch_command)):
        subparser = commands.add_parser(command)
        subparser.add_argument("nix_options", nargs="*", help="options for evaluating the flake, after --")
        subparser.set_defaults(function=function)
    subparser = commands.add_parser("check", help="used by framework-rebuild for each build step")
    subparser.add_argument("derivations", nargs="+")
    subparser.set_defaults(function=check)
    subparser = commands.add_parser("log")
    subparser.add_argument("--follow", "-f", action="store_true")
    subparser.set_defaults(function=log)
    options = parser.parse_args()
    return options.function(options)


if __name__ == "__main__":
    raise SystemExit(main())
