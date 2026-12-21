#!/usr/bin/env bash
# Build/evaluate with the owner's cache and Git credentials. Elevate private
# input downloads, signing and installation; keys never enter derivations.
set -euo pipefail
if [[ $EUID == 0 ]]; then
    echo 'Run this command as your regular user, without sudo.' >&2
    exit 1
fi
action=${1:-boot}
case "$action" in
    boot|switch|build) ;;
    *) echo "Usage: $0 [boot|switch|build] [--heavy-local] [--pinned-floppa] [-- NIX_BUILD_OPTIONS...]" >&2; exit 1 ;;
esac
if [[ $action != build && ! -e /etc/NIXOS ]]; then
    echo 'Install boot/switch configurations from NixOS. Use build when preparing from another OS.' >&2
    exit 1
fi
if (( $# )); then shift; fi
heavy=server
if [[ ${1:-} == --heavy-local ]]; then heavy=local; shift; fi
floppa=installed
if [[ ${1:-} == --pinned-floppa ]]; then floppa=pinned; shift; fi
if [[ ${1:-} == -- ]]; then shift; fi
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$repo"
mkdir -p .work
exec 9>.work/framework-rebuild.lock
flock -n 9 || { echo 'Another Framework rebuild is already running.' >&2; exit 1; }
# Keep the installed Floppa build across unrelated rebuilds. An explicit
# override (just local-update) or --pinned-floppa takes precedence.
previous_arg=
for arg in "$@"; do
    if [[ $previous_arg == --override-input && $arg == floppa-vpn ]]; then
        floppa=explicit
    fi
    previous_arg=$arg
done
local_floppa=/nix/var/nix/profiles/system/etc/floppa-local
if [[ $floppa == installed && -d $local_floppa ]]; then
    source_path=$(readlink -e "$local_floppa")
    [[ $source_path == /nix/store/* && -f $source_path/flake.nix ]] || exit 1
    echo "Keeping local Floppa from $source_path"
    set -- "$@" --override-input floppa-vpn "path:$source_path"
fi
# Root runs uv from the root-owned system profile, never from the user's PATH.
# Building from another OS falls back to the pinned Nixpkgs store path.
uv=/run/current-system/sw/bin/uv
if [[ ! -x $uv ]]; then
    uv=$(nix build --no-link --print-out-paths --inputs-from "$repo" nixpkgs#uv)/bin/uv
fi
base="$repo#nixosConfigurations.framework.config"
# Evaluate each step once. Long compilations run on the build server: fetch
# what it has built and never start one here unasked (docs/heavy-builds.md).
build() {
    local derivation
    derivation=$(nix eval --raw "$base.$1.drvPath" "${@:3}")
    if [[ $heavy == server ]]; then
        "$uv" run --offline --no-cache --no-project --no-managed-python \
            "$repo/scripts/framework-heavy.py" check "$derivation"
    fi
    nix build "$derivation^out" --out-link "$2" "${@:3}"
}
build system.build.frameworkEnvironments result-environments "$@"
specialisation=
if [[ $action == switch ]]; then
    desktop=$(jq -er '.current | select(type == "string") | select(test("^[a-z][a-z0-9_-]*$"))' \
        /run/current-system/etc/framework-environments.json)
    primary=$(jq -er '.current' result-environments)
    if [[ $desktop != "$primary" ]]; then
        specialisation=$desktop
        build "specialisation.\"$specialisation\".configuration.system.build.frameworkEnvironments" \
            result-environments "$@"
    fi
fi
sudo env PYTHONDONTWRITEBYTECODE=1 "$uv" run --offline --no-cache --no-project --no-managed-python \
    "$repo/modules/framework-environments/home.py" \
    --manifest "$(readlink -e result-environments)" preflight --action "$action"
build system.build.frameworkModuleSigningPlan result-module-signing "$@"
sudo "$repo/scripts/sign-framework-modules.sh" "$(readlink -e result-module-signing)"
# Update only the public input, with the normal user's ownership/credentials.
nix flake update signed-modules
# Build with the owner's cache/credentials, then sign outside derivations.
build system.build.frameworkEfiPlan result-efi-plan "$@"
sudo "$repo/scripts/prepare-framework-loader.sh" "$(readlink -e result-efi-plan)"
build system.build.toplevel result-framework "$@"
system=$(readlink -e result-framework)
activation=$system
if [[ -n $specialisation ]]; then
    activation=$(readlink -e "$system/specialisation/$specialisation")
fi
# Recheck the exact closure and live mount after a potentially long build.
sudo env PYTHONDONTWRITEBYTECODE=1 "$uv" run --offline --no-cache --no-project --no-managed-python \
    "$repo/modules/framework-environments/home.py" \
    --manifest "$activation/etc/framework-environments.json" preflight --action "$action"
if [[ $action == build ]]; then
    echo "Built $system; the installed system is unchanged."
    exit 0
fi
if [[ $action == switch ]]; then
    sudo "$activation/bin/switch-to-configuration" dry-activate
fi
install_configuration() {
    if [[ -n $specialisation ]]; then
        # Publish the complete generation, then activate only the current desktop.
        sudo "$system/bin/switch-to-configuration" boot || return "$?"
        sudo "$activation/bin/switch-to-configuration" test
    else
        sudo "$system/bin/switch-to-configuration" "$action"
    fi
}
previous=$(readlink -e /nix/var/nix/profiles/system || true)
sudo nix-env --profile /nix/var/nix/profiles/system --set "$system"
if install_configuration; then
    echo "Installed $system ($action); activation target: $activation."
else
    # Restore only the pointer we changed, never a concurrently selected system.
    if [[ -n $previous && $(readlink -e /nix/var/nix/profiles/system) == "$system" ]]; then
        sudo nix-env --profile /nix/var/nix/profiles/system --set "$previous"
    fi
    echo 'Installation failed. The previous profile was retained where possible; inspect the activation log before retrying.' >&2
    exit 1
fi
