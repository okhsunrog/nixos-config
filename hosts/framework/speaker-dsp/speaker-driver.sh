# Swap the audio driver without a reboot: `sudo speaker-driver hda` returns to
# snd_hda_intel (no correction) until the next boot, `sof` goes back.
if [[ $EUID != 0 || -z ${SUDO_USER:-} || ! ${1:-} =~ ^(sof|hda)$ ]]; then
    echo 'Usage: sudo speaker-driver sof|hda' >&2
    exit 1
fi
driver=$1
user() { systemctl --user --machine "$SUDO_USER@.host" "$@"; }

# Both drivers read the choice from snd_intel_dspcfg, so everything that uses it
# has to go; which modules those are depends on what the kernel autoloaded.
remove() {
    local holder
    [[ -d /sys/module/$1 ]] || return 0
    for holder in "/sys/module/$1/holders/"*; do
        [[ ! -e $holder ]] || remove "${holder##*/}"
    done
    rmmod "$1" 2>/dev/null || true
}

unload() {
    for _ in 1 2 3 4 5; do
        remove snd_soc_skl_hda_dsp
        remove snd_intel_dspcfg
        [[ -d /sys/module/snd_intel_dspcfg ]] || return 0
        sleep 0.5
    done
    echo 'The sound modules are still in use.' >&2
    return 1
}

load() {
    local name
    if [[ $1 == sof ]]; then
        modprobe snd_intel_dspcfg dsp_driver=3
        modprobe snd_sof tplg_filename=sof-hda-fw13.tplg
        modprobe snd_sof_pci_intel_mtl
        name=sof-hda-dsp
    else
        modprobe snd_intel_dspcfg dsp_driver=1
        modprobe snd_hda_intel
        name=HDA-Intel
    fi
    for _ in {1..40}; do
        ! grep -q "$name" /proc/asound/cards || return 0
        sleep 0.25
    done
    echo "$name did not appear." >&2
    return 1
}

user stop pipewire.socket pipewire-pulse.socket wireplumber pipewire-pulse pipewire || true
sleep 1
status=0
if ! { unload && load "$driver"; }; then
    status=1
    # A module that stayed loaded still holds the previous choice.
    previous=hda
    if [[ $(cat /sys/module/snd_intel_dspcfg/parameters/dsp_driver 2>/dev/null) == 3 && $driver == hda ]]; then
        previous=sof
    fi
    echo "Returning to $previous." >&2
    [[ $previous == sof ]] || unload || true
    load "$previous" || true
fi
user start pipewire.socket pipewire-pulse.socket pipewire wireplumber pipewire-pulse
cat /proc/asound/cards
exit "$status"
