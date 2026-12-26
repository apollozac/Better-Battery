#!/usr/bin/env python3
"""Render the louder L1 v4 alerts offline, including the original 1% sigh.

Standard library only. No Apple recordings or samples. Run from any directory.
Keep L1's pitches, timing and attack. Raise the sustain and gently compress
the loudest peaks so all four cues carry better at the same device volume.
"""

import hashlib
import json
import math
from pathlib import Path
import random
import struct
import wave

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "Resources/Sounds"
RATE = 48_000
PEAK = 10 ** (-.8 / 20)
SCORES = {
    "Low": [(0.025, 69, .23, .78, .42), (.305, 65, .38, 1, .23)],
    "Target": [(.025, 69, .18, .64, .48), (.165, 74, .36, 1, .62)],
    "Full": [(.025, 62, .23, .59, .38), (.195, 74, .54, 1, .68),
             (.195, 78, .50, .29, .46), (.195, 62, .52, .19, .28)],
    # The familiar low-battery descent, then a lingering semitone sigh.
    "Critical": [(.025, 69, .23, .78, .42), (.315, 65, .30, 1, .23),
                 (.690, 64, .62, .88, .16)],
}


def note(pitch, duration, brightness):
    frequency = 440 * 2 ** ((pitch - 69) / 12)
    samples = []
    for index in range(round(duration * RATE)):
        time = index / RATE
        phase = 2 * math.pi * frequency * time
        attack = math.sin(min(time / .013, 1) * math.pi / 2) ** 2
        release = .5 - .5 * math.cos(math.pi * min((duration - time) / .060, 1))
        envelope = attack * release * math.exp(-.75 * time / duration)
        settling = -.002 * .022 * (1 - math.exp(-time / .022))
        body = 2 * math.pi * frequency * (time + settling)
        value = (math.sin(body)
                 + (.075 + .13 * brightness * math.exp(-time / .080)) * math.sin(body * 2)
                 + .05 * math.sin(body * 3)
                 + .10 * brightness * math.exp(-time / .020) * math.sin(phase * 3.18)
                 + .022 * brightness * math.exp(-time / .012) * math.sin(phase * 4.71))
        samples.append(value * envelope)
    return samples


def window_rms(samples):
    window = round(.1 * RATE)
    return max(math.sqrt(sum(v * v for v in samples[i:i + window]) / window)
               for i in range(0, len(samples) - window + 1, window // 4))


def render(score):
    duration = max(start + length for start, _, length, _, _ in score) + .043 + .060
    samples = [0.0] * math.ceil(duration * RATE)
    for start, pitch, length, amplitude, brightness in score:
        rendered = note(pitch, length, brightness)
        for delay, strength in ((0, 1), (.021, .026), (.043, .009)):
            offset = round((start + delay) * RATE)
            for index, sample in enumerate(rendered):
                samples[offset + index] += amplitude * strength * sample
    # Smooth only the highest peaks (particularly the full-charge chord).
    # Keep the remainder linear, then normalize before 16-bit quantization.
    knee = .53
    span = .82 - knee
    def soften(sample):
        excess = abs(sample) - knee
        if excess <= 0:
            return sample
        return math.copysign(knee + span * math.tanh(excess / span), sample)

    samples = [soften(v) for v in samples]
    gain = PEAK / max(abs(v) for v in samples)
    rng = random.Random(20261020)
    result = []
    for sample in samples:
        sample *= gain
        dither = rng.random() - rng.random() if abs(sample) > 1e-10 else 0
        result.append(round(sample * 32767 + dither))
    assert max(abs(v) for v in result) < 32768 * 10 ** (-.79 / 20)
    assert all(v == 0 for v in result[:480] + result[-480:])
    return result


def main():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    report = []
    for kind, score in SCORES.items():
        samples = render(score)
        path = OUTPUT / f"BetterBattery-{kind}.wav"
        with wave.open(str(path), "wb") as audio:
            audio.setnchannels(1)
            audio.setsampwidth(2)
            audio.setframerate(RATE)
            audio.writeframes(struct.pack(f"<{len(samples)}h", *samples))
        report.append({
            "file": path.name,
            "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
            "seconds": round(len(samples) / RATE, 3),
            "peak_dbfs": round(20 * math.log10(max(abs(v) for v in samples) / 32768), 2),
            "window_rms_dbfs": round(20 * math.log10(window_rms(samples) / 32768), 2),
            "rms_dbfs": round(10 * math.log10(sum((v / 32768) ** 2 for v in samples) / len(samples)), 2),
        })
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
