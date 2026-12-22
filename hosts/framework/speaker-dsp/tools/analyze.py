#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.12"
# dependencies = ["numpy", "scipy", "soundfile"]
# ///
"""Show what each listening mode does to a recording: overload, distortion, loudness."""

import argparse
import json
import pathlib
import subprocess
import tempfile

import dsp
import numpy as np


def record(seconds, path):
    """Record what is playing, digitally and before the DSP; the microphone is not used."""
    sink = subprocess.run(["wpctl", "inspect", "@DEFAULT_AUDIO_SINK@"], check=True, capture_output=True, text=True)
    name = next(line.split('"')[1] for line in sink.stdout.splitlines() if "node.name" in line)
    command = ["pw-record", "--target", name, "-P", "{ stream.capture.sink = true }"]
    command += ["--rate", str(dsp.RATE), "--channels", "2", "--format", "f32", str(path)]
    print(f"Recording {seconds:g} s from {name}")
    process = subprocess.Popen(command, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        process.wait(seconds)
        raise SystemExit("pw-record stopped early")
    except subprocess.TimeoutExpired:
        process.send_signal(2)
        process.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("file", nargs="?", help="WAV, FLAC, OGG or MP3")
    parser.add_argument("--live", type=float, metavar="SECONDS", help="use what is playing now instead of a file")
    parser.add_argument("--start", type=float, default=0, metavar="SECONDS")
    parser.add_argument("--end", type=float, metavar="SECONDS")
    options = parser.parse_args()
    if (options.file is None) == (options.live is None):
        parser.error("give either a file or --live SECONDS")
    if options.live:
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory, "live.wav")
            record(options.live, path)
            audio = dsp.load(path)
    else:
        audio = dsp.load(options.file, options.start, options.end)
    if len(audio) < dsp.RATE or np.abs(audio).max() < 1e-3:
        raise SystemExit("This is silent or shorter than a second.")

    tuning = json.loads(dsp.TUNING.read_text())
    blobs = dsp.build_blobs(tuning)
    print(f"{len(audio) / dsp.RATE:.0f} s, peak {np.abs(audio).max():.2f}, {dsp.loudness(audio):.1f} LUFS\n")
    print("mode   distortion  clipped samples  loudness  problems")
    for mode in tuning["trim_db"]:
        result = dsp.measure(tuning, mode, blobs[mode], audio)
        # A stray clipped sample per second is inaudible.
        problems = dsp.problems(result, allowed_clips=len(audio) // dsp.RATE)
        print(f"{mode:6s} {result['distortion']:7.1f} dB {result['clipped']:16d} {result['loudness']:9.1f}  {', '.join(problems) or 'none'}")
    print("\nDistortion includes normal compression, so compare the modes; lower is cleaner.")
    print("If a mode shows no problems but crackles, try a lower volume: the speakers may be the limit.")


main()
