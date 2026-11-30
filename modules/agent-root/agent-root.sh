# Time-boxed passwordless sudo. The sudoers rule carries its own NOTAFTER
# deadline, so the window also ends across suspend and without the timer;
# the timer only removes the expired file.
user=@user@
dataset=@dataset@
keep=@keep@
grant=/run/sudoers.d/agent-root
until_file=/run/agent-root.until
unit=agent-root-expire
umask 022

usage() {
    echo 'Usage: sudo agent-root on [DURATION] | sudo agent-root off | agent-root status' >&2
    echo 'DURATION is like 30m or 2h: default 2h, at most 24h.' >&2
    exit 2
}
need_root() {
    [[ $EUID == 0 ]] || { echo "Run with sudo: sudo agent-root $1" >&2; exit 1; }
}
close() {
    rm -f "$grant" "$until_file"
    systemctl stop "$unit.timer" 2>/dev/null || true
}

case "${1:-status}" in
    on)
        need_root on
        [[ ${2:-2h} =~ ^([1-9][0-9]{0,4})([smh])$ ]] || usage
        seconds=${BASH_REMATCH[1]}
        case ${BASH_REMATCH[2]} in
            m) seconds=$((seconds * 60)) ;;
            h) seconds=$((seconds * 3600)) ;;
        esac
        (( seconds <= 86400 )) || usage
        if [[ -n $dataset ]]; then
            # A rollback point from before the session, bootable from the loader.
            zfs snapshot "$dataset@agent-root-$(date +%Y%m%d-%H%M%S)"
            # Keep only this tool's newest snapshots; never touch other names.
            snapshots=()
            while IFS= read -r name; do
                [[ $name =~ ^"$dataset"@agent-root-[0-9]{8}-[0-9]{6}$ ]] && snapshots+=("$name")
            done < <(zfs list -H -t snapshot -d 1 -o name -s creation "$dataset")
            for ((i = 0; i < ${#snapshots[@]} - keep; i++)); do
                zfs destroy "${snapshots[i]}" || echo "Could not remove ${snapshots[i]}" >&2
            done
        fi
        close
        deadline=$(( $(date +%s) + seconds ))
        staged=$(mktemp /run/agent-root.XXXXXX)
        trap 'rm -f "$staged"' EXIT
        printf '%s ALL=(ALL:ALL) NOTAFTER=%s NOPASSWD: ALL\n' \
            "$user" "$(date -u -d "@$deadline" +%Y%m%d%H%M%SZ)" > "$staged"
        chmod 0440 "$staged"
        # A syntax error in an included file would disable sudo altogether.
        visudo -cqf "$staged"
        mv "$staged" "$grant"
        echo "$deadline" > "$until_file"
        if ! systemd-run --quiet --collect --unit="$unit" --timer-property=AccuracySec=1s \
            --on-calendar="$(date -u -d "@$deadline" '+%Y-%m-%d %H:%M:%S UTC')" \
            "$(realpath "$0")" off; then
            close
            echo 'Could not schedule the cleanup; the window stays closed.' >&2
            exit 1
        fi
        echo "Passwordless sudo for $user until $(date -d "@$deadline" '+%F %T')."
        ;;
    off)
        need_root off
        close
        echo 'Passwordless sudo is closed.'
        ;;
    status)
        if [[ -r $until_file ]] && (( $(<"$until_file") > $(date +%s) )); then
            echo "open until $(date -d "@$(<"$until_file")" '+%F %T')"
        else
            echo closed
        fi
        ;;
    *) usage ;;
esac
