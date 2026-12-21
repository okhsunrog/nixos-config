# Usage: power-log [boot|before-sleep|after-sleep|shutdown]
# Without an argument, print the recorded events.

state=${STATE_DIRECTORY:-/var/lib/power-log}
ec_device=${EC_DEVICE:-/dev/cros_ec}
kmsg=${KMSG:-/dev/kmsg}
events=$state/events.log

get() {
  cat "$1" 2>/dev/null || echo '?'
}

usb_c_ports() {
  local port name
  for port in /sys/class/typec/port?; do
    [ -e "$port" ] || continue
    name=${port##*/}
    if [ -e "$port-partner" ]; then
      # The kernel brackets the active role: "[source] sink".
      echo "$name:$(get "$port/power_role" | sed 's/.*\[\(.*\)\].*/\1/')"
    fi
  done | paste -sd,
}

usb_devices() {
  local product
  for product in /sys/bus/usb/devices/[0-9]*/product; do
    [ -e "$product" ] && get "$product" | tr -cd '[:print:]' && echo
  done | paste -sd,
}

shutdown_kind() {
  systemctl list-jobs --no-legend 2>/dev/null |
    grep -oE '(poweroff|reboot|halt|kexec|soft-reboot)\.target' | head -n 1 || true
}

previous_event() {
  [ -s "$events" ] || return 0
  tail -n 1 "$events" | sed -n 's/.* event=\([^ ]*\).*/\1/p'
}

# suspend-then-hibernate usually ends before it hibernates. Ask the EC only when
# the kernel got as far as S4, so that opening the lid does not query it.
reached_s4() {
  dmesg | awk '/power-log: before sleep/ { s4 = 0 } /sleep state S4/ { s4 = 1 } END { exit !s4 }'
}

# The EC keeps the last reasons it cut power, but only until it restarts.
read_ec() {
  local now=$1 report uptime dump
  for _ in 1 2 3 4 5; do
    [ -c "$ec_device" ] && break
    sleep 2
  done
  if ! [ -c "$ec_device" ]; then
    echo 'ec=unavailable'
    return
  fi
  if ! report=$(timeout 10 ectool uptimeinfo 2>&1); then
    echo 'ec=error'
    return
  fi
  dump=$state/ec-$(date -d "@$now" +%Y%m%d-%H%M%S).log
  {
    echo "$report"
    timeout 10 ectool panicinfo 2>&1 || true
    timeout 10 ectool console 2>&1 || true
  } >"$dump"

  uptime=$(sed -n 's/^EC uptime: \([0-9]*\).*/\1/p' <<<"$report")
  [ -n "$uptime" ] || {
    echo 'ec=unparsed'
    return
  }
  echo "ec_started=$(date -d "@$((now - uptime))" +%FT%T)"
  echo "ec_flags=\"$(sed -n 's/^EC reset flags at last EC boot: //p' <<<"$report")\""
  # "<EC seconds>.<ms>: <reason>", one line per reset, as wall-clock time.
  sed -n 's/^[[:space:]]*\([0-9]\+\)\.[0-9]*: \(.*\)/\1 \2/p' <<<"$report" |
    while read -r at reason; do
      echo "cpu_off=\"$(date -d "@$((now - uptime + at))" +%FT%T) $reason\""
    done
}

record() {
  local event=$1 now line battery=/sys/class/power_supply/BAT1
  now=$(date +%s)
  line="$(date -d "@$now" +%FT%T) event=$event"
  case $event in
    boot) line+=" previous=$(previous_event)" ;;
    shutdown) line+=" kind=$(shutdown_kind)" ;;
  esac
  line+=" uptime_s=$(cut -d. -f1 /proc/uptime)"
  line+=" suspends=$(get /sys/power/suspend_stats/success)"
  line+=" ac=$(get /sys/class/power_supply/ACAD/online)"
  line+=" battery=$(get $battery/capacity)%"
  line+=" charge_uah=$(get $battery/charge_now)"
  line+=" voltage_uv=$(get $battery/voltage_now)"
  line+=" usb_c=$(usb_c_ports)"
  line+=" usb=\"$(usb_devices)\""
  if [ "$event" = before-sleep ]; then
    echo 'power-log: before sleep' >"$kmsg" || true
  elif [ "$event" = boot ] || { [ "$event" = after-sleep ] && reached_s4; }; then
    line+=" $(read_ec "$now" | paste -sd' ')"
  fi
  echo "$line" | tee -a "$events"
  # The machine may lose power right after this.
  sync "$events"

  find "$state" -maxdepth 1 -name 'ec-*.log' | sort -r | tail -n +101 | xargs -r rm --
}

case ${1:-show} in
  boot | before-sleep | after-sleep | shutdown) record "$1" ;;
  show) cat "$events" ;;
  *)
    echo "usage: power-log [boot|before-sleep|after-sleep|shutdown]" >&2
    exit 2
    ;;
esac
