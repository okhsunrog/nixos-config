#!/usr/bin/env bash
set -euo pipefail
if (( EUID == 0 )); then echo 'Run without sudo.' >&2; exit 1; fi
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
cd "$repo/apps"
flake="path:$PWD"
mkdir -p "$repo/.work"
exec 9>"$repo/.work/framework-apps.lock"
flock -n 9 || { echo 'Another application update is running.' >&2; exit 1; }

update_binary() {
    local package=$1 version hash file index
    case "$package" in
        chatgpt)
            file=packages/chatgpt.nix
            index=$(curl -fsSL https://persistent.oaistatic.com/codex-app-prod/linux/deb/dists/stable/main/binary-amd64/Packages)
            version=$(awk '/^Version: / {print $2; exit}' <<< "$index")
            hash=$(awk '/^SHA256: / {print $2; exit}' <<< "$index")
            grep -Fxq "Filename: pool/main/c/chatgpt/chatgpt_${version}_amd64.deb" <<< "$index" || return 1
            ;;
        solidcraft)
            file=packages/solidcraft-bin.nix
            index=$(curl -fsSL https://api.github.com/repos/tangency-labs/solidcraft/releases/latest)
            version=$(jq -er '.tag_name | ltrimstr("v")' <<< "$index")
            hash=$(jq -er --arg name "solidcraft-$version-linux-x86_64.tar.gz" \
                '.assets[] | select(.name == $name) | .digest | ltrimstr("sha256:")' <<< "$index")
            ;;
    esac
    [[ $version =~ ^[0-9]+(\.[0-9]+)+$ && $hash =~ ^[0-9a-f]{64}$ ]] || return 1
    hash=$(nix hash convert --hash-algo sha256 --to sri "$hash")
    echo "$package $version"
    sed -i -E "s|^( +version = )\"[^\"]+\";|\1\"$version\";|;s|^( +hash = )\"sha256-[^\"]+\";|\1\"$hash\";|" "$file"
}

case "${1:-switch}" in
    update)
        case "${2:-all}" in
            chatgpt|solidcraft) update_binary "$2" ;;
            rio) nix flake update rio-src ;;
            zen) nix flake update zen-browser ;;
            ayugram) nix flake update ayugram-plengine ;;
            nixpkgs) nix flake update nixpkgs ;;
            all)
                update_binary chatgpt
                update_binary solidcraft
                nix flake update nixpkgs rio-src zen-browser ayugram-plengine
                ;;
            *) echo "Unknown update target: $2" >&2; exit 2 ;;
        esac
        ;;
    rollback)
        profile=$(readlink "$HOME/.nix-profile")
        current=$(readlink "$profile")
        number=${current#profile-}
        number=${number%-link}
        [[ $number =~ ^[0-9]+$ ]] || exit 1
        previous="$(dirname "$profile")/profile-$((number - 1))-link/manifest.json"
        if ! jq -e -s 'all(.[]; .elements["framework-apps"] != null) and
            (map(.elements | del(.["framework-apps"])) | unique | length == 1)' \
            "$profile/manifest.json" "$previous" >/dev/null; then
            echo 'No adjacent application-only generation. Review nix profile history.' >&2
            exit 1
        fi
        exec nix profile rollback --profile "$profile" --to "$((number - 1))"
        ;;
    switch|build) ;;
    *) echo 'Usage: framework-apps [build|switch|update [chatgpt|solidcraft|rio|zen|ayugram|nixpkgs]|rollback]' >&2; exit 2 ;;
esac

# The path flake is self-contained. Skip evaluating all desktop dependencies
# when its NAR is identical to the one already active in the profile.
entry=$(nix profile list --json | jq -c '.elements["framework-apps"] // {}')
installed=$(jq -r '.storePaths[0] // empty' <<< "$entry")
if [[ -n $installed ]]; then
    jq -e --arg flake "$flake" '.originalUrl == $flake and .active' <<< "$entry" >/dev/null || {
        echo 'Unexpected framework-apps source or inactive profile entry.' >&2
        exit 1
    }
    hash=$(nix hash path "$PWD" | jq -Rr '@uri')
    if [[ -d $installed ]] && jq -e --arg hash "narHash=$hash" \
        '.url | split("?")[1] | split("&") | index($hash) != null' <<< "$entry" >/dev/null; then
        echo "$installed"
        exit 0
    fi
fi

drv=$(nix eval --raw "$flake#framework-apps.drvPath")
export FRAMEWORK_HEAVY_APPS=1
if ! framework-heavy check "$drv"; then
    framework-heavy build
    echo 'Retry framework-apps switch after the remote build finishes.' >&2
    exit 1
fi
out=$(nix build --no-link --print-out-paths "$drv^out")
echo "$out"
if [[ ${1:-switch} == build ]]; then exit 0; fi
if [[ $installed == "$out" ]]; then exit 0; fi
if [[ -n $installed ]]; then
    nix profile upgrade framework-apps
else
    nix profile add "$flake#framework-apps"
fi
nix profile list --json | jq -e --arg out "$out" '.elements["framework-apps"].storePaths == [$out]' >/dev/null
