# Listening modes for the built-in speakers: raw, dsp, soft. Plugging in
# headphones, or a reboot, returns to the default (default.nix).
blobs=@blobs@
card=hw:sofhdadsp
prefix='Post Mixer Analog Playback'

usage() {
    echo 'Usage: speaker-mode raw|dsp|soft|toggle|next|status' >&2
    exit 1
}

# `toggle` is bound to a key, so it reports on screen as well.
notify=
report() {
    echo "$1"
    [[ -z $notify ]] || notify-send -a speaker-mode -t 1500 \
        -h string:x-canonical-private-synchronous:speaker-mode "Speakers: $1" || true
}
fail() {
    report "$1" >&2
    exit 1
}

control() { amixer -D "$card" cget "name='$1'" 2>/dev/null | sed -n 's/^  : values=//p'; }
switch() { amixer -q -D "$card" cset "name='$prefix $1 switch'" "$2" >/dev/null; }
blob() {
    local output
    output=$(sof-ctl -D "$card" -i 4 -c "name='$prefix $1 bytes'" -b -s "$2" 2>&1) || {
        echo "$output" >&2
        return 1
    }
}

load() {
    local mode=$1
    if [[ $mode == raw ]]; then
        switch MBDRC off
        switch Limiter off
    fi
    blob 'IIR Eq' "$blobs/$mode/iir.bin"
    blob 'FIR Eq' "$blobs/$mode/fir.bin"
    blob Matrix "$blobs/$mode/matrix.bin"
    if [[ $mode != raw ]]; then
        blob MBDRC "$blobs/$mode/mbdrc.bin"
        blob Limiter "$blobs/$mode/limiter.bin"
        switch MBDRC on
        switch Limiter on
    fi
}

# Whether the DSP holds the equalizer of a mode; the first 40 bytes are headers.
loaded() {
    local file result=0
    file=$(mktemp)
    sof-ctl -D "$card" -i 4 -c "name='$prefix FIR Eq bytes'" -b -o "$file" >/dev/null 2>&1 || true
    cmp -s -i 40 "$file" "$blobs/$1/fir.bin" || result=1
    rm -f "$file"
    return "$result"
}

current() {
    if [[ $(control "$prefix MBDRC switch") != on ]]; then
        echo raw
    elif loaded soft; then
        echo soft
    else
        echo dsp
    fi
}

(($# == 1)) || usage
mode=$1
[[ $mode != toggle ]] || notify=1
[[ -n $(control "$prefix MBDRC switch") ]] || fail 'the SOF driver is not running (see speaker-driver)'
[[ $(control 'Speaker Playback Switch') == on,on ]] || fail 'not the active output; headphones stay unprocessed'
case $mode in
    toggle) if [[ $(current) == dsp ]]; then mode=soft; else mode=dsp; fi ;;
    next)
        case $(current) in
            raw) mode=dsp ;;
            dsp) mode=soft ;;
            *) mode=raw ;;
        esac
        ;;
esac
case $mode in
    status) ;;
    raw | dsp | soft) load "$mode" ;;
    *) usage ;;
esac
result=$(current)
[[ $mode == status || $result == "$mode" ]] || fail "still $result, $mode did not load"
report "$result"
