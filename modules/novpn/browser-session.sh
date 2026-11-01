# shellcheck shell=bash
# Chromium's portal code otherwise moves its main PID into app.slice.
# Preserve desktop D-Bus services but hide the user manager, preventing escape
# from novpn.slice through StartTransientUnit.
runtime=$(mktemp -d "$XDG_RUNTIME_DIR/novpn-yandex.XXXXXX")
rules=(--filter --talk=org.freedesktop.portal.* --own=org.mpris.MediaPlayer2.*
       --own=org.chromium.* --own=ru.yandex.*)
while read -r name _; do
    case "$name" in
        :*|org.freedesktop.systemd1|org.freedesktop.DBus) continue ;;
    esac
    rules+=(--talk="$name")
done < <(busctl --user --no-pager --no-legend list)
xdg-dbus-proxy "$DBUS_SESSION_BUS_ADDRESS" "$runtime/bus" "${rules[@]}" &
proxy=$!
cleanup() {
    kill "$proxy" 2>/dev/null || true
    wait "$proxy" 2>/dev/null || true
    rm -rf "$runtime"
}
trap cleanup EXIT
ready=false
for ((i = 0; i < 100; i++)); do
    if [[ -S "$runtime/bus" ]]; then ready=true; break; fi
    kill -0 "$proxy" 2>/dev/null || exit 1
    sleep 0.02
done
"$ready" || exit 1
export DBUS_SESSION_BUS_ADDRESS="unix:path=$runtime/bus"
"$@"
