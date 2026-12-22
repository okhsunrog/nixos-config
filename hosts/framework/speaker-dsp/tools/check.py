"""Fail when loud material overloads a tuning: check.py [TUNING]

Quiet test signals hide this. Both faults this looks for passed every
frequency-response check and were only heard on real music.
"""

import json
import pathlib
import sys

import dsp
import numpy as np


def material():
    sweep = np.arange(4 * dsp.RATE) / dsp.RATE
    octaves = np.log(16000 / 40)
    sweep = 0.99 * np.sin(2 * np.pi * 40 * 4 / octaves * (np.exp(sweep / 4 * octaves) - 1))
    noise = np.random.default_rng(4).standard_normal((4 * dsp.RATE, 2))
    return {
        "music": dsp.music(8),
        "slow music": dsp.music(8, seed=2, tempo=84),
        "full-scale sweep": np.stack([sweep, sweep], 1),
        # Reaches the top of the band, where lossy music has nothing.
        "white noise": 0.15 * np.clip(noise, -4, 4),
    }


def main():
    path = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else dsp.TUNING
    tuning = json.loads(path.read_text())
    failures = []
    signals = material()
    for mode, blobs in sorted(dsp.build_blobs(tuning).items()):
        if "limiter" in blobs:
            gain, frequency = dsp.highest_gain(tuning, mode)
            print(f"{mode:10s} largest filter gain {gain:.1f} dB at {frequency:.0f} Hz")
            if gain > tuning["headroom_db"]:
                failures.append(f"{mode}: a full-scale tone at {frequency:.0f} Hz overloads the filters")
        for name, audio in signals.items():
            result = dsp.measure(tuning, mode, blobs, audio)
            print(f"{mode:10s} {name:16s}", "  ".join(f"{k} {v:.4g}" for k, v in result.items()))
            failures += [f"{mode}, {name}: {text}" for text in dsp.problems(result)]
    if failures:
        sys.exit("\n".join(failures))


main()
