# Speaker correction on the audio DSP

The built-in speakers are corrected by the Intel audio DSP through SOF: a
high-pass and an FIR equalizer, a 4-band compressor, stereo widening and a
limiter. `dsp` reproduces the EasyEffects profile "Gracefu's Edits" from
[framework-dsp](https://github.com/cab404/framework-dsp). ALSA UCM loads the
correction when the speakers become the output and switches it off for
headphones. HDMI, USB and Bluetooth never pass through it.

## Listening modes

```sh
speaker-mode raw      # no processing
speaker-mode dsp      # the full correction (default)
speaker-mode soft     # smoothed, with at most 7.5 dB of boost
speaker-mode toggle   # dsp <-> soft; Mod+S in Niri
speaker-mode next     # cycle through all three
```

The modes are matched in loudness (`trim_db` in `tuning.json`). Another
mode lasts until headphones are plugged in or the session restarts;
`defaultMode` in `default.nix` sets the one that comes back. The key is in
`~/.config/niri/dms/binds.kdl`.

## Rollback

```sh
sudo speaker-driver hda   # snd_hda_intel, uncorrected, until the next boot
sudo speaker-driver sof   # back to the DSP
```

To go back permanently, remove `./speaker-dsp` from
`hosts/framework/default.nix` and rebuild, or boot the previous generation.

## Something crackles

```sh
cd hosts/framework/speaker-dsp/tools
./analyze.py --live 20                      # what is playing now
./analyze.py song.flac --start 195 --end 205
```

This runs the recording through SOF's own code on the CPU and shows overload,
clipping and distortion for every mode. `--live` records the digital signal,
not the microphone, and keeps nothing.

## Changing the sound

`design.py` derives a gentler mode from `dsp`; `soft` was made with its
defaults. A new name adds a mode to `speaker-mode`, and `--audio` matches the
loudness on a real recording:

```sh
./design.py --name middle --boost 11            # only show the curve
./design.py --name middle --boost 11 --write    # store it in tuning.json
nix build .#checks.x86_64-linux.speaker-dsp     # must pass before installing
framework-rebuild boot
```

Everything else is edited in `tuning.json` by hand; `build-blobs.py` turns it
into SOF control blobs. A mode's own section replaces only the settings it
lists. Levels are relative to full scale as in EasyEffects: the script subtracts
`headroom_db` before the filters and the limiter gives it back.

The check plays loud material, because a filter that is exact on quiet signals
can still saturate on music.

The compressor values are fitted, not copied: SOF detects peaks and EasyEffects
RMS, so equal numbers do not sound equal. SOF's limiter is not a brick wall
either: raising its threshold or `trim_db` lets drum hits clip.

After a `sof-firmware` update, check that `speaker-mode status` still prints
`dsp`. If the firmware moves to a new SOF release, change the version in
`sof.nix` as well, so that the check runs the same code.
