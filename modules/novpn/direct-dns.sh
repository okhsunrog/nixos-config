# shellcheck shell=bash
# Keep the host filesystem/session, overriding only the resolver's view of /etc.
# Bind the directory, not resolv.conf's inode: NM replaces that file atomically.
args=(--dev-bind / / --ro-bind /etc /run/novpn/host-etc --tmpfs /etc)
# glibc otherwise asks the host's nscd, which uses the host's VPN resolver.
if [[ -d /run/nscd ]]; then args+=(--tmpfs /run/nscd); fi
for entry in /etc/* /etc/.[!.]* /etc/..?*; do
    [[ -e "$entry" || -L "$entry" ]] || continue
    case "${entry##*/}" in
        resolv.conf|nsswitch.conf) continue ;;
    esac
    args+=(--symlink "/run/novpn/host-etc/${entry##*/}" "$entry")
done
args+=(--symlink /run/novpn/resolv.conf /etc/resolv.conf
       --symlink @nsswitch@ /etc/nsswitch.conf)
exec bwrap "${args[@]}" -- "$@"
