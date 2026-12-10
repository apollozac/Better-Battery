#!/usr/bin/env python3
"""Render original Better Battery sound studies using only Python's stdlib.

Usage:
    python3 script/render_notification_tones.py

Outputs are audition assets, not installed notification sounds. Notes, envelopes,
and partials are synthesized here; no recordings or system sounds are sampled.
"""

import argparse
import json
import math
from pathlib import Path
import random
import struct
import wave


SAMPLE_RATE = 48_000
ROOT = Path(__file__).resolve().parents[1]

# name, start (seconds), MIDI note, duration, amplitude, brightness
SCORES = {
    "01-low-battery": [
        (0.025, 74, 0.31, 0.82, 0.65),
        (0.205, 71, 0.34, 0.88, 0.55),
        (0.410, 67, 0.53, 1.00, 0.42),
    ],
    "02-target-reached": [
        (0.025, 74, 0.38, 0.76, 0.72),
        (0.235, 79, 0.67, 1.00, 0.82),
    ],
    "03-fully-charged": [
        (0.025, 67, 0.39, 0.58, 0.62),
        (0.175, 71, 0.42, 0.66, 0.72),
        (0.325, 74, 0.46, 0.78, 0.82),
        (0.510, 79, 0.88, 1.00, 0.96),
        # A quiet lower octave supports the last note without another attack.
        (0.516, 67, 0.82, 0.19, 0.35),
    ],
}

DESCRIPTIONS = {
    "01-low-battery": "Three falling, increasingly rounded notes: energy running low.",
    "02-target-reached": "Two rising notes landing gently: the chosen target is reached.",
    "03-fully-charged": "Four rising notes with a supported final note: complete and full.",
}

VOICES = {
    "glass": {
        "attack": 0.009, "decay_divisor": 4.6, "bend": 0.0,
        "partials": ((1, 1, 1), (2.002, .23, .62), (3, .085, .43), (4.006, .025, .30)),
        "reflections": ((0, 1), (.043, .075), (.079, .035)),
    },
    "felt": {
        "attack": 0.018, "decay_divisor": 4.2, "bend": 0.0,
        "partials": ((1, 1, 1), (2, .065, .5), (3, .12, .55), (5, .018, .3)),
        "reflections": ((0, 1), (.039, .035)),
    },
    "droplet": {
        "attack": 0.006, "decay_divisor": 5.0, "bend": 1.8,
        "partials": ((1, 1, 1), (2, .14, .40), (3.001, .035, .25)),
        "reflections": ((0, 1), (.052, .10), (.087, .035)),
    },
    "digital": {
        "attack": 0.007, "decay_divisor": 2.5, "bend": 0.0,
        "partials": ((1, 1, 1), (3, .07, .65)),
        "reflections": ((0, 1),),
    },
    "bell": {
        "attack": 0.008, "decay_divisor": 4.1, "bend": 0.0,
        "partials": ((1, 1, 1), (2.001, .28, .85), (2.756, .075, .35),
                     (4.003, .10, .50), (6.01, .022, .25)),
        "reflections": ((0, 1), (.049, .085), (.091, .04)),
    },
}


def chime(midi, duration, brightness, voice="glass"):
    profile = VOICES[voice]
    frequency = 440 * 2 ** ((midi - 69) / 12)
    count = round(duration * SAMPLE_RATE)
    attack = profile["attack"]
    decay = duration / profile["decay_divisor"]
    # Higher partials fade faster, leaving a smooth, rounded tail.
    partials = profile["partials"]
    bend = 2 ** (profile["bend"] / 12) - 1
    rendered = []
    for index in range(count):
        time = index / SAMPLE_RATE
        phase_time = time + bend * .04 * (1 - math.exp(-time / .04))
        onset = math.sin(min(time / attack, 1.0) * math.pi / 2) ** 2
        release = min(max((duration - time) / 0.055, 0.0), 1.0)
        release = 0.5 - 0.5 * math.cos(math.pi * release)
        sample = sum(
            amplitude
            * (1 if ratio == 1 else brightness)
            * math.exp(-time / (decay * damping))
            * math.sin(2 * math.pi * frequency * ratio * phase_time)
            for ratio, amplitude, damping in partials
        )
        rendered.append(onset * release * sample)
    return rendered


def render(score, voice="glass"):
    duration = max(start + length for start, _, length, _, _ in score) + 0.12
    samples = [0.0] * math.ceil(duration * SAMPLE_RATE)
    for start, midi, length, amplitude, brightness in score:
        note = chime(midi, length, brightness, voice)
        # Subtle early reflections give the dry chime a little space.
        for delay, strength in VOICES[voice]["reflections"]:
            offset = round((start + delay) * SAMPLE_RATE)
            for index, sample in enumerate(note):
                samples[offset + index] += sample * amplitude * strength

    # Match short-window RMS across the set, retaining at least 8 dB headroom.
    window = round(0.1 * SAMPLE_RATE)
    loudest = max(
        math.sqrt(sum(x * x for x in samples[i:i + window]) / window)
        for i in range(0, len(samples) - window + 1, window // 4)
    )
    peak = max(abs(x) for x in samples)
    gain = min(10 ** (-18.5 / 20) / loudest, 10 ** (-8 / 20) / peak)
    return [sample * gain for sample in samples]


def write_wav(path, samples):
    rng = random.Random(20261020)
    pcm = bytearray()
    for sample in samples:
        # Deterministic triangular dither at one 16-bit quantization step.
        dither = rng.random() - rng.random() if abs(sample) > 1e-10 else 0
        value = round(sample * 32767 + dither)
        if not -32768 <= value <= 32767:
            raise ValueError(f"Clipping in {path.name}")
        pcm.extend(struct.pack("<h", value))
    with wave.open(str(path), "wb") as audio:
        audio.setnchannels(1)
        audio.setsampwidth(2)
        audio.setframerate(SAMPLE_RATE)
        audio.writeframes(pcm)
    # Validate the delivery file, including silent endpoints and headroom.
    with wave.open(str(path), "rb") as audio:
        assert audio.getnchannels() == 1 and audio.getsampwidth() == 2
        assert audio.getframerate() == SAMPLE_RATE
        decoded = struct.unpack(f"<{audio.getnframes()}h", audio.readframes(audio.getnframes()))
    assert decoded[0] == decoded[-1] == 0
    peak = max(abs(value) for value in decoded) / 32768
    assert 0 < peak < 0.4 and len(samples) / SAMPLE_RATE < 30
    return {
        "file": path.name,
        "seconds": round(len(samples) / SAMPLE_RATE, 3),
        "peak_dbfs": round(20 * math.log10(peak), 2),
        "sample_rate": SAMPLE_RATE,
        "channels": 1,
        "bits": 16,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output", type=Path, default=ROOT / "outputs/sound-studies/v1"
    )
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    report = []
    sequence = [0.0] * round(SAMPLE_RATE * 0.25)
    for name, score in SCORES.items():
        samples = render(score)
        stats = write_wav(args.output / f"{name}.wav", samples)
        stats["description"] = DESCRIPTIONS[name]
        report.append(stats)
        sequence.extend(samples)
        sequence.extend([0.0] * round(SAMPLE_RATE * 0.85))
    write_wav(args.output / "all-three.wav", sequence)
    (args.output / "manifest.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
