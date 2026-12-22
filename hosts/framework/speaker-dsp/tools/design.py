#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.12"
# dependencies = ["numpy", "scipy", "soundfile"]
# ///
"""Derive a gentler mode from the dsp correction and store it in tuning.json."""

import argparse
import json
import re

import dsp
import numpy as np
from scipy import optimize

SIZE = 1 << 16
FREQUENCY = np.fft.rfftfreq(SIZE, 1 / dsp.RATE)
Z = np.exp(-2j * np.pi * FREQUENCY / dsp.RATE)


def decibels(response):
    return 20 * np.log10(np.maximum(np.abs(response), 1e-9))


def response(sections):
    result = np.ones_like(Z)
    for b, a in sections:
        result = result * (b[0] + b[1] * Z + b[2] * Z**2) / (a[0] + a[1] * Z + a[2] * Z**2)
    return result


def section(kind, frequency, q, gain=0.0):
    """Audio EQ Cookbook high-pass or peaking filter."""
    w = 2 * np.pi * frequency / dsp.RATE
    alpha, cosine, a = np.sin(w) / 2 / q, np.cos(w), 10 ** (gain / 40)
    if kind == "highpass":
        b = [(1 + cosine) / 2, -(1 + cosine), (1 + cosine) / 2]
        a = [1 + alpha, -2 * cosine, 1 - alpha]
    else:
        b, a = [1 + alpha * a, -2 * cosine, 1 - alpha * a], [1 + alpha / a, -2 * cosine, 1 - alpha / a]
    return [x / a[0] for x in b], [x / a[0] for x in a]


def crossover(tuning):
    """What the compressor's band split and make-up gains add to quiet signals."""
    pairs = []
    for frequency in tuning["crossover_hz"]:
        w = np.tan(np.pi * frequency / dsp.RATE)
        n = 1 / (1 + 2**0.5 * w + w * w)
        a = [1, 2 * (w * w - 1) * n, (1 - 2**0.5 * w + w * w) * n]
        pairs.append((response([([w * w * n, 2 * w * w * n, w * w * n], a)] * 2), response([([n, -2 * n, n], a)] * 2)))
    (l0, h0), (l1, h1), (l2, h2) = pairs
    gains = [10 ** (band["gain_db"] / 20) for band in tuning["bands"]]
    return sum(g * band for g, band in zip(gains, (l1 * l0, l1 * h0, h1 * l2, h1 * h2)))


def smoothed_target(tuning, boost, smooth):
    """The dsp curve, averaged over `smooth` octaves, with its boosts limited."""
    sections = [(s["b"], s["a"]) for s in tuning["iir"]]
    curve = decibels(response(sections) * np.fft.rfft(tuning["fir"], SIZE) * crossover(tuning))
    grid = np.geomspace(30, 22000, 2400)
    octave = 2399 / np.log2(22000 / 30)
    curve = np.interp(grid, FREQUENCY, curve)
    curve[grid < 130] = np.interp(130, grid, curve)  # the high-pass is added separately
    window = np.hanning((int(octave * 2 * smooth) | 1) + 2)[1:-1]
    padded = np.pad(10 ** (curve / 10), len(window) // 2, mode="edge")
    curve = 10 * np.log10(np.convolve(padded, window / window.sum(), "valid"))
    middle = curve[(grid > 500) & (grid < 5000)].mean()
    curve = curve - middle
    curve = np.where(curve > 0, boost * np.tanh(curve / boost), curve)
    return np.interp(FREQUENCY, grid, curve), middle


def fit(target, compressor, highpass):
    """Split a curve into biquads for the bass and a 256-tap FIR for the rest."""
    wanted = target - decibels(compressor)
    grid = np.searchsorted(FREQUENCY, np.geomspace(60, 1500, 200))
    level = np.interp(1500, FREQUENCY, wanted)

    def peaks(p):
        return [section("peak", np.exp(p[i]), np.exp(p[i + 1]), p[i + 2]) for i in (0, 3, 6)]

    def error(p):
        return np.concatenate([decibels(response(peaks(p)))[grid] + level - wanted[grid], 0.05 * p[2::3]])

    start = [np.log(150), 0, 3, np.log(500), 0, -5, np.log(900), 0, -2]
    # A larger boost would need its own headroom inside the IIR stage.
    bounds = (np.tile([np.log(70), np.log(0.3), -14], 3), np.tile([np.log(1600), np.log(3), 4.5], 3))
    peaking = peaks(optimize.least_squares(error, start, bounds=bounds).x)

    magnitude = 10 ** ((wanted - decibels(response(peaking))) / 20)
    cepstrum = np.fft.irfft(np.log(magnitude))
    fold = np.zeros(SIZE)
    fold[[0, SIZE // 2]], fold[1 : SIZE // 2] = 1, 2
    minimum_phase = np.exp(np.fft.rfft(cepstrum * fold))
    # Up to the very top: an unconstrained last kilohertz ends up 40 dB too loud.
    points = np.unique(np.concatenate([np.searchsorted(FREQUENCY, np.geomspace(6, 24000, 1100)), np.arange(SIZE // 4, SIZE // 2, 64), [SIZE // 2]]))
    weight = 1 / np.abs(minimum_phase[points])
    matrix = np.exp(-2j * np.pi * np.outer(FREQUENCY[points], np.arange(256)) / dsp.RATE) * weight[:, None]
    values = minimum_phase[points] * weight
    system = np.vstack([matrix.real, matrix.imag, 1e-3 * np.eye(256)])
    taps = np.linalg.lstsq(system, np.concatenate([values.real, values.imag, np.zeros(256)]), rcond=None)[0]

    butterworth = [section("highpass", highpass, q) for q in (0.5176, 0.7071, 1.9319)]
    return butterworth + peaking, taps


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--name", default="soft", help="mode to create or replace (default: soft)")
    parser.add_argument("--boost", type=float, default=7.5, help="largest boost in dB; dsp has about 18")
    parser.add_argument("--smooth", type=float, default=0.5, help="smoothing in octaves")
    parser.add_argument("--highpass", type=float, default=95, help="bass cut-off in Hz")
    parser.add_argument("--audio", help="recording to match the loudness on, instead of synthetic music")
    parser.add_argument("--write", action="store_true", help="store the mode in tuning.json")
    options = parser.parse_args()
    if not re.fullmatch(r"[a-z][a-z0-9]*", options.name) or options.name in ("dsp", "raw", "headphones"):
        parser.error("the name must be a new lowercase word, not dsp, raw or headphones")

    tuning = json.loads(dsp.TUNING.read_text())
    target, middle = smoothed_target(tuning, options.boost, options.smooth)
    sections, taps = fit(target, crossover(tuning), options.highpass)
    number = lambda value, digits: float(f"{value:.{digits}g}")
    tuning["trim_db"][options.name] = tuning["trim_db"]["dsp"]

    def candidate(gain):
        tuning[options.name] = {
            "iir": [{"b": [number(x, 12) for x in b], "a": [number(x, 12) for x in a]} for b, a in sections],
            "fir": [number(x, 7) for x in taps * 10 ** ((middle + gain) / 20)],
        }
        return dsp.build_blobs(tuning)

    audio = dsp.load(options.audio) if options.audio else dsp.music(10)
    wanted = dsp.loudness(dsp.run(audio, candidate(0)["dsp"]))
    low, high = -8.0, 8.0
    for _ in range(7):
        gain = (low + high) / 2
        blobs = candidate(gain)[options.name]
        difference = dsp.loudness(dsp.run(audio, blobs)) - wanted
        low, high = (low, gain) if difference > 0 else (gain, high)

    curves = {"dsp": (tuning["iir"], tuning["fir"]), options.name: (tuning[options.name]["iir"], tuning[options.name]["fir"])}
    print("   Hz" + "".join(f"{name:>9s}" for name in curves) + "   (dB relative to the 500 Hz - 5 kHz average)")
    table = []
    for iir, fir in curves.values():
        curve = decibels(response([(s["b"], s["a"]) for s in iir]) * np.fft.rfft(fir, SIZE) * crossover(tuning))
        table.append(curve - curve[(FREQUENCY > 500) & (FREQUENCY < 5000)].mean())
    for frequency in (60, 100, 150, 250, 500, 1000, 1850, 3000, 5000, 8000, 12000, 16000):
        print(f"{frequency:5d}" + "".join(f"{np.interp(frequency, FREQUENCY, curve):9.1f}" for curve in table))
    print(f"loudness: {difference:+.1f} dB from dsp")
    if options.write:
        dsp.save(tuning)
        print(f"Stored {options.name} in {dsp.TUNING}. Rebuild to install it.")
    else:
        print("Nothing stored; add --write to keep it.")


main()
