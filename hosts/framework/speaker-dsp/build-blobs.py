"""Turn tuning.json into SOF IPC4 control blobs: build-blobs.py TUNING OUTDIR

Writes one directory per listening mode (raw, dsp, soft) plus `headphones`. The
structures come from sof/src/include/user/{eq,fir}.h and
sof/src/audio/{drc,multiband_drc}; every file starts with the TLV and ABI
headers that ALSA UCM's cset-tlv expects.
"""

import json
import math
import pathlib
import struct
import sys

RATE = 48000
ABI = (3 << 24) | (29 << 12) | 1


def wrap(payload):
    header = struct.pack("<4sIII4I", b"SOF4", 0, len(payload), ABI, 0, 0, 0, 0)
    return struct.pack("<II", 3, len(header) + len(payload)) + header + payload


def fixed(value, fraction, bits=32):
    result = round(value * (1 << fraction))
    if not -(1 << (bits - 1)) <= result < 1 << (bits - 1):
        raise ValueError(f"{value} does not fit Q{bits - fraction}.{fraction}")
    return result


def linear(db):
    return 10 ** (db / 20)


def biquad(b, a, gain=1.0):
    shift = 0
    while abs(gain) < 0.5:
        gain *= 2
        shift += 1
    # SOF stores the feedback coefficients with the opposite sign.
    words = [-a[2], -a[1], b[2], b[1], b[0]]
    return struct.pack("<7i", *(fixed(w, 30) for w in words), shift, fixed(gain, 14))


FLAT = biquad([1, 0, 0], [1, 0, 0])


def eq_iir(sections):
    body = struct.pack("<2i2I4I", 0, 0, len(sections), len(sections), 0, 0, 0, 0)
    body += b"".join(sections)
    return struct.pack("<3I4I", 28 + len(body), 2, 1, 0, 0, 0, 0) + body


def eq_fir(taps):
    if len(taps) % 4 or len(taps) > 256:
        raise ValueError("SOF needs a multiple of 4 taps, at most 256")
    shift = -math.ceil(math.log2(max(abs(t) for t in taps) + 2**-15))
    quantized = [max(-32768, min(32767, round(t * 2**shift * 32768))) for t in taps]
    body = struct.pack("<2h2h4I", 0, 0, len(taps), shift, 0, 0, 0, 0)
    body += struct.pack(f"<{len(taps)}h", *quantized)
    return struct.pack("<I2H4I", 24 + len(body), 2, 1, 0, 0, 0, 0) + body


def knee_curve(threshold, x, k):
    if x < threshold:
        return x
    return threshold + (1 - math.exp(-k * (x - threshold))) / k


def knee_slope(threshold, x, k):
    step = 1.001
    rise = knee_curve(threshold, x * step, k) / knee_curve(threshold, x, k)
    return math.log(rise) / math.log(step)


# From sof/src/audio/drc/tune/sof_drc_gen_coefs.m: a polynomial through the
# four release zones.
RELEASE_ZONES = (0.09, 0.16, 0.42, 0.98)
RELEASE_FIT = (
    (0.9999999999999998, 1.8432219684323923e-16, -1.9373394351676423e-16, 8.824516011816245e-18),
    (-1.5788320352845888, 2.3305837032074286, -0.9141194204840429, 0.1623677525612032),
    (0.5334142869106424, -1.272736789213631, 0.9258856042207512, -0.18656310191776226),
    (0.08783463138207234, -0.1694162967925622, 0.08588057951595272, -0.00429891410546283),
    (-0.042416883008123074, 0.1115693827987602, -0.09764676325265872, 0.028494263462021576),
)


def compressor(threshold, knee, ratio, attack, release, gain_db, lookahead=0.002):
    start, end, slope = linear(threshold), linear(threshold + knee), 1 / ratio
    low, high, k = 0.1, 10000.0, 5.0
    for _ in range(40):
        if knee_slope(start, end, k) < slope:
            high = k
        else:
            low = k
        k = math.sqrt(low * high)
    base = knee_curve(start, end, k) * end**-slope
    saturation = 0.0025 * RATE
    frames = [zone * release * RATE for zone in RELEASE_ZONES]
    polynomial = [sum(c * f for c, f in zip(row, frames)) for row in RELEASE_FIT]
    return struct.pack(
        "<22i",
        1,
        fixed(threshold, 24),
        fixed(knee, 24),
        fixed(ratio, 24),
        fixed(lookahead, 30),
        fixed(start, 30),
        fixed(slope, 30),
        fixed(k, 20),
        fixed(start + 1 / k, 24),
        fixed(-math.exp(k * start) / k, 24),
        fixed(end, 24),
        fixed(base, 30),
        # The complete make-up gain; SOF's own scripts add an automatic one.
        fixed(linear(gain_db), 24),
        fixed(1 / (attack * RATE), 30),
        fixed(-1 / saturation, 30),
        fixed(linear(2 / saturation) - 1, 30),
        5,
        *(fixed(value, 12) for value in polynomial),
    )


def drc(**parameters):
    body = compressor(**parameters)
    return struct.pack("<5I", 20 + len(body), 0, 0, 0, 0) + body


def multiband(crossover, bands):
    body = FLAT * 4
    for frequency in crossover:
        # Butterworth sections; SOF runs each twice for a Linkwitz-Riley filter.
        w = math.tan(math.pi * frequency / RATE)
        n = 1 / (1 + math.sqrt(2) * w + w * w)
        a = [1, 2 * (w * w - 1) * n, (1 - math.sqrt(2) * w + w * w) * n]
        body += biquad([w * w * n, 2 * w * w * n, w * w * n], a)
        body += biquad([n, -2 * n, n], a)
    body += b"".join(compressor(**band) for band in bands)
    return struct.pack("<3I8I", 44 + len(body), len(bands), 0, *[0] * 8) + body


def matrix(direct, cross):
    cells = [0] * 64
    cells[0] = cells[9] = fixed(direct, 10, 16)
    cells[1] = cells[8] = fixed(cross, 10, 16)
    return struct.pack("<I64h", 0, *cells)


def transparent(trim_db=0):
    # The compressor and the limiter have no neutral setting (their crossover
    # rotates phase and clips loud material); these modes switch them off.
    return {
        "iir": eq_iir([FLAT]),
        "fir": eq_fir([32767 / 32768, 0, 0, 0]),
        "matrix": matrix(linear(trim_db), 0),
    }


def correction(tuning, mode):
    # A mode may replace any of the settings, e.g. only the equalizer.
    tuning = {**tuning, **tuning.get(mode, {})}
    # All of the headroom is taken in the numerator of the first section: a
    # section saturates before its output gain is applied, so attenuating there
    # is too late for loud music. The limiter's make-up gain gives it back.
    headroom = tuning["headroom_db"]
    first, *rest = tuning["iir"]
    sections = [biquad([c * linear(-headroom) for c in first["b"]], first["a"])]
    sections += [biquad(s["b"], s["a"]) for s in rest]
    bands = [{**b, "threshold": b["threshold"] - headroom} for b in tuning["bands"]]
    base = tuning["stereo_base"]
    limiter = dict(tuning["limiter"])
    limiter["threshold"] -= headroom
    return {
        "iir": eq_iir(sections),
        "fir": eq_fir(tuning["fir"]),
        "mbdrc": multiband(tuning["crossover_hz"], bands),
        "matrix": matrix(1 + base, -base),
        "limiter": drc(**limiter, gain_db=headroom + tuning["trim_db"][mode]),
    }


def main():
    tuning = json.loads(pathlib.Path(sys.argv[1]).read_text())
    output = pathlib.Path(sys.argv[2])
    modes = {
        "raw": transparent(tuning["trim_db"]["raw"]),
        "dsp": correction(tuning, "dsp"),
        "soft": correction(tuning, "soft"),
        "headphones": transparent(),
    }
    for mode, blobs in modes.items():
        directory = output / mode
        directory.mkdir(parents=True)
        for name, payload in blobs.items():
            (directory / f"{name}.bin").write_bytes(wrap(payload))


main()
