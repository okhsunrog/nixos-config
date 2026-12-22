"""Run a speaker tuning through SOF's own code on the host and measure it.

Shared by analyze.py, design.py and check.py. The testbench executes the same
fixed-point sources as the firmware, so overload inside a stage shows up here.
"""

import json
import math
import os
import pathlib
import re
import struct
import subprocess
import sys
import tempfile

import numpy as np
from scipy import signal

RATE = 48000
SPEAKER_DSP = pathlib.Path(__file__).resolve().parent.parent
TUNING = SPEAKER_DSP / "tuning.json"
CONTROLS = {"iir": "IIR Eq", "fir": "FIR Eq", "mbdrc": "MBDRC", "matrix": "Matrix", "limiter": "Limiter"}
STAGES = tuple(CONTROLS)
# The testbench loads the controls after the first samples have passed.
WARMUP = RATE // 2


def save(tuning):
    """Write tuning.json with one filter section or compressor band per line."""
    text = json.dumps(tuning, indent=1)
    text = re.sub(r"\[\s+([-\d.e+,\s]+?)\s+\]", lambda m: "[" + " ".join(m[1].split()) + "]", text)
    text = re.sub(r'\{\s+("(?:b|threshold)"[^{}]*?)\s+\}', lambda m: "{ " + " ".join(m[1].split()) + " }", text)

    def wrap(match):
        indent, taps = match[1], match[2].split(", ")
        rows = [indent + " " + ", ".join(taps[i : i + 8]) for i in range(0, len(taps), 8)]
        return f'{indent}"fir": [\n' + ",\n".join(rows) + f"\n{indent}]"

    text = re.sub(r'( +)"fir": \[([^\]]*)\]', wrap, text)
    assert json.loads(text) == tuning
    TUNING.write_text(text + "\n")


def load(path, start=0.0, end=None):
    """Stereo samples at the DSP's rate."""
    import soundfile

    audio, rate = soundfile.read(path, always_2d=True)
    audio = audio[int(start * rate) : None if end is None else int(end * rate)]
    audio = audio[:, :2] if audio.shape[1] > 1 else np.repeat(audio, 2, axis=1)
    if rate != RATE:
        divisor = math.gcd(rate, RATE)
        audio = signal.resample_poly(audio, RATE // divisor, rate // divisor, axis=0)
    return audio


def testbench():
    if "SPEAKER_TESTBENCH" not in os.environ:
        flake = f"{SPEAKER_DSP.parents[2]}#speaker-testbench"
        command = ["nix", "build", "--no-link", "--print-out-paths", flake]
        output = subprocess.run(command, check=True, stdout=subprocess.PIPE, text=True).stdout
        os.environ["SPEAKER_TESTBENCH"] = output.strip()
    return pathlib.Path(os.environ["SPEAKER_TESTBENCH"])


def build_blobs(tuning):
    """{mode: {stage: control payload}} from the script that the system uses."""
    with tempfile.TemporaryDirectory() as directory:
        source, output = pathlib.Path(directory, "tuning.json"), pathlib.Path(directory, "blobs")
        source.write_text(json.dumps(tuning))
        subprocess.run([sys.executable, SPEAKER_DSP / "build-blobs.py", source, output], check=True)
        return {
            mode.name: {file.stem: file.read_bytes() for file in mode.iterdir()}
            for mode in output.iterdir()
        }


def run(audio, blobs, last="limiter"):
    """The output of the chain up to and including one stage."""
    active = STAGES[: STAGES.index(last) + 1]
    with tempfile.TemporaryDirectory() as directory:
        path = pathlib.Path(directory)
        padded = np.concatenate([np.zeros((WARMUP, 2)), audio, np.zeros((RATE // 10, 2))])
        samples = np.clip(np.round(padded * 2.0**31), -(2**31), 2**31 - 1)
        samples.astype("<i4").tofile(path / "in.raw")
        script = ["#!/bin/sh"]
        for stage, control in CONTROLS.items():
            name = f"Post Mixer Analog Playback {control}"
            enabled = stage in active and stage in blobs
            if enabled:
                words = struct.unpack(f"<{len(blobs[stage]) // 4}I", blobs[stage])
                (path / f"{stage}.txt").write_text(",".join(map(str, words)) + "\n")
                script.append(f'sof-ctl -c name="{name} bytes" -s {path}/{stage}.txt')
            if stage in ("mbdrc", "limiter"):
                script.append(f'amixer -c0 cset name="{name} switch" {"on" if enabled else "off"}')
        (path / "controls.sh").write_text("\n".join(script) + "\n")
        command = [testbench() / "bin/sof-testbench4", "-r", str(RATE), "-c", "2", "-b", "S32_LE"]
        command += ["-p", "1,2", "-d", "1", "-t", testbench() / "speaker.tplg"]
        command += ["-i", path / "in.raw", "-o", path / "out.raw", "-s", path / "controls.sh"]
        subprocess.run(command, check=True, capture_output=True, timeout=300)
        return np.fromfile(path / "out.raw", "<i4").reshape(-1, 2)[WARMUP:] / 2.0**31


def exact_filters(tuning, mode, audio):
    """What the IIR and FIR stages should produce, in floating point."""
    tuning = {**tuning, **tuning.get(mode, {})}
    output = audio * 10 ** (-tuning["headroom_db"] / 20)
    for section in tuning["iir"]:
        output = signal.lfilter(section["b"], section["a"], output, axis=0)
    return signal.oaconvolve(output, np.array(tuning["fir"])[:, None], axes=0)[: len(audio)]


def highest_gain(tuning, mode):
    """(dB, Hz) of the filters' largest gain. More than the headroom overloads."""
    impulse = np.zeros((1 << 16, 2))
    impulse[0] = 1
    spectrum = np.abs(np.fft.rfft(exact_filters(tuning, mode, impulse)[:, 0]))
    peak = int(np.argmax(spectrum))
    return 20 * np.log10(spectrum[peak]) + tuning["headroom_db"], peak * RATE / len(impulse)


def align(reference, output):
    """Cut the processing delay off output."""
    size = min(len(reference), len(output), 12 * RATE)
    padded = 2 * size
    spectra = [np.fft.rfft(x[:size].sum(1), padded) for x in (reference, output)]
    cross = spectra[1] * np.conj(spectra[0])
    # Phase only: a repeating riff would otherwise match one note off.
    correlation = np.fft.irfft(cross / (np.abs(cross) + 1e-12 * np.abs(cross).max()))
    delay = int(np.argmax(np.abs(correlation[: RATE // 5])))
    output = output[delay : delay + len(reference)]
    return reference[: len(output)], output


def filter_error(tuning, mode, blobs, audio):
    """dB of anything the filter stages add to the exact result: noise or overload."""
    exact, output = align(exact_filters(tuning, mode, audio), run(audio, blobs, "fir"))
    return 10 * np.log10(((output - exact) ** 2).sum() / (exact**2).sum() + 1e-15)


def distortion(audio, output):
    """dB of content that is not a linear function of the input, 120 Hz to 8 kHz.

    Fast gain changes count as well, so a compressor never reaches the floor of
    about -90: compare modes with each other rather than with a fixed limit.
    """
    clean, output = (x.mean(1) for x in align(audio, output))
    window = {"fs": RATE, "nperseg": 4096, "noverlap": 3072}
    frequency, coherence = signal.coherence(clean, output, **window)
    power = signal.welch(output, **window)[1]
    bands = []
    for low, high in zip((120, 250, 500, 1000, 2000, 4000), (250, 500, 1000, 2000, 4000, 8000)):
        band = (frequency >= low) & (frequency < high)
        coherent = (power * coherence)[band].sum()
        bands.append(10 * np.log10((power[band].sum() - coherent) / coherent + 1e-9))
    return float(np.mean(bands))


def loudness(audio):
    """Integrated loudness, ITU-R BS.1770."""
    shelf = ([1.53512485958697, -2.69169618940638, 1.19839281085285], [1, -1.69065929318241, 0.73248077421585])
    highpass = ([1, -2, 1], [1, -1.99004745483398, 0.99007225036621])
    for b, a in (shelf, highpass):
        audio = signal.lfilter(b, a, audio, axis=0)
    size, hop = RATE * 2 // 5, RATE // 10
    starts = range(0, max(1, len(audio) - size), hop)
    power = np.array([(audio[i : i + size] ** 2).mean(0).sum() for i in starts]) + 1e-12
    level = lambda x: -0.691 + 10 * np.log10(x)
    gated = power[level(power) > -70]
    if not len(gated):
        return -70.0
    return float(level(gated[level(gated) > level(gated.mean()) - 10].mean()))


def clipped(output):
    return int((np.abs(output) >= 1 - 1e-6).any(axis=1).sum())


def measure(tuning, mode, blobs, audio):
    output = run(audio, blobs)
    result = {"clipped": clipped(output), "loudness": loudness(output), "distortion": distortion(audio, output)}
    if "limiter" in blobs:
        result["filters"] = filter_error(tuning, mode, blobs, audio)
        result["before_limiter"] = float(np.abs(run(audio, blobs, "matrix")).max())
    return result


def problems(result, allowed_clips=0):
    found = {
        "the filters overload": result.get("filters", -99) > -50,
        "the limiter input overloads": result.get("before_limiter", 0) > 0.99,
        "the output clips": result["clipped"] > allowed_clips,
    }
    return [text for text, present in found.items() if present]


# Roughly the average octave-band spectrum of rock and pop records, in dB.
SPECTRUM = {30: -8, 63: 0, 125: 0, 250: -3, 500: -6, 1000: -8, 2000: -11, 4000: -14, 8000: -19, 16000: -28, 24000: -40}


def balance(audio):
    """Give audio the spectrum of a typical record; loudness depends on it."""
    frequency, power = signal.welch(audio.mean(1), RATE, nperseg=8192)
    centres = np.geomspace(35, 20000, 28)
    bands = [(frequency >= c / 1.25) & (frequency < c * 1.25) for c in centres]
    levels = np.array([10 * np.log10(power[band].sum() + 1e-15) for band in bands])
    target = np.interp(np.log(centres), np.log(list(SPECTRUM)), list(SPECTRUM.values()))
    spectrum = np.fft.rfft(audio, axis=0)
    bins = np.fft.rfftfreq(len(audio), 1 / RATE)
    gain = np.interp(np.log(np.maximum(bins, 1)), np.log(centres), np.clip(target - levels + (levels - target).mean(), -20, 20))
    return np.fft.irfft(spectrum * 10 ** (gain / 20)[:, None], len(audio), axis=0)


def music(seconds, seed=1, tempo=112):
    """Loud, dense stand-in for a mastered track: drums, bass, chords and a lead."""
    random = np.random.default_rng(seed)
    beat = 60 / tempo
    mix = np.zeros((int((seconds + 6) * RATE), 2))

    def add(sound, start, pan=0.0, gain=1.0):
        first = int(start * RATE)
        gains = gain * np.array([np.cos((pan + 1) * np.pi / 4), np.sin((pan + 1) * np.pi / 4)])
        mix[first : first + len(sound)] += sound[:, None] * gains

    def decay(length, attack, fall):
        t = np.arange(length) / RATE
        return np.minimum(t / attack, 1) * np.exp(-t / fall)

    def noise(length, edges, kind):
        return signal.sosfilt(signal.butter(2, edges, kind, fs=RATE, output="sos"), random.standard_normal(length))

    size = int(0.45 * RATE)
    t = np.arange(size) / RATE
    kick = np.sin(2 * np.pi * (48 * t + 2.4 * (1 - np.exp(-t / 0.04)))) * decay(size, 0.002, 0.13)
    snare = noise(size, (180, 9000), "band") * decay(size, 0.001, 0.09) + 0.5 * np.sin(2 * np.pi * 190 * t) * decay(size, 0.001, 0.08)
    hat = noise(size // 3, 7000, "high") * decay(size // 3, 0.0005, 0.03)
    for index in range(int(seconds / beat) + 1):
        now = index * beat
        root = (55, 65.4, 49, 73.4)[index // 4 % 4]
        add(kick if index % 2 == 0 else snare, now, gain=1.1 if index % 2 == 0 else 0.55)
        add(hat, now, 0.4, 0.25)
        add(hat, now + beat / 2, 0.4, 0.25)
        t = np.arange(int(beat * RATE)) / RATE
        fade = np.minimum(1, np.minimum(t / 0.01, (beat - t) / 0.03))
        add(sum(np.sin(2 * np.pi * root * h * t) / h**1.3 for h in range(1, 9)) * fade, now, gain=0.33)
        pitch = root * random.choice([8, 9, 10, 12])
        lead = sum(np.sin(2 * np.pi * pitch * h * t) / h**0.9 for h in range(1, 10))
        add(lead * decay(len(t), 0.02, 0.5), now, 0.1, 0.12)
        if index % 4 == 0:
            t = np.arange(int(4 * beat * RATE)) / RATE
            fade = np.minimum(1, np.minimum(t / 0.05, (4 * beat - t) / 0.1))
            for pan, ratio in zip((-0.8, -0.4, 0, 0.4, 0.8), (4, 5, 6, 8, 10)):
                harmonics = [h for h in range(1, 14) if root * ratio * h < 18000]
                chord = sum(np.sin(2 * np.pi * root * ratio * h * t + random.uniform(0, 6)) / h for h in harmonics)
                add(chord * fade, now, pan, 0.07)
    mix = balance(mix[: int(seconds * RATE)])
    mix = np.tanh(1.6 * mix / np.percentile(np.abs(mix), 99.9))
    return mix / np.abs(mix).max() * 0.99
