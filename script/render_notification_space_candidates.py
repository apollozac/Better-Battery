#!/usr/bin/env python3
"""Five original space-themed audition families; preserve approved 2B+ as A.

    python3 script/render_notification_space_candidates.py

These are audition files only. Nothing is installed in the app. The synthesized
voices use gentle FM, detuning, envelopes and short diffuse reflections, without
recordings, speech, alarms, or system-sound samples.
"""

import hashlib
import json
import math
import shutil
import struct
import wave

from render_notification_tones import ROOT, SAMPLE_RATE, write_wav
from render_notification_variations import KINDS, make_audition_sheet


OUTPUT = ROOT / "outputs/sound-studies/five-options/space"
REFERENCE = ROOT / "outputs/sound-studies/five-options/refinements"
TAU = 2 * math.pi
STYLES = [
    ("a", "Candidate A · Warm felt", "Your selected 2B+ set, unchanged. The reference."),
    ("b", "Candidate B · Orbital", "Rounded synth notes glide into focus, with a soft orbital echo."),
    ("c", "Candidate C · Starlight", "Bright, weightless crystal tones with a faint shimmering halo."),
    ("d", "Candidate D · Deep space", "Lower, warm resonances: a quieter spacecraft-console direction."),
    ("e", "Candidate E · Pulsar", "Precise electronic pulses with a subtle, breathing texture."),
    ("f", "Candidate F · Aurora", "Soft, floating harmonics that bloom and gently settle."),
]
LABELS = ["A", "B", "C", "D", "E", "F"]

# onsets have enough separation to retain the more deliberate low cue in A.
# Each entry: onset (s), MIDI pitch, duration (s), relative amplitude.
SCORES = {
    "b": {
        "low": [(.025, 69, .40, .76), (.230, 65, .43, .84), (.450, 62, .55, 1)],
        "target": [(.025, 69, .38, .76), (.195, 74, .60, 1)],
        "full": [(.025, 62, .38, .58), (.155, 66, .39, .66),
                 (.285, 69, .41, .77), (.425, 74, .68, 1), (.425, 62, .66, .16)],
    },
    "c": {
        "low": [(.025, 76, .42, .78), (.235, 72, .44, .87), (.455, 69, .57, 1)],
        "target": [(.025, 72, .38, .74), (.205, 79, .63, 1)],
        "full": [(.025, 72, .35, .55), (.150, 76, .37, .64),
                 (.275, 79, .40, .76), (.415, 84, .70, 1), (.415, 72, .68, .16)],
    },
    "d": {
        "low": [(.025, 64, .43, .82), (.255, 60, .46, .89), (.500, 57, .58, 1)],
        "target": [(.025, 64, .41, .76), (.220, 69, .62, 1)],
        "full": [(.025, 57, .39, .60), (.170, 61, .40, .68),
                 (.315, 64, .44, .79), (.470, 69, .72, 1), (.470, 57, .70, .17)],
    },
    "e": {
        "low": [(.025, 74, .30, .80), (.245, 69, .33, .88), (.475, 62, .46, 1)],
        "target": [(.025, 69, .27, .76), (.185, 74, .47, 1)],
        "full": [(.025, 62, .26, .58), (.140, 66, .27, .66),
                 (.255, 69, .29, .78), (.385, 74, .55, 1), (.385, 62, .53, .14)],
    },
    "f": {
        "low": [(.025, 71, .45, .77), (.245, 67, .47, .85), (.480, 64, .62, 1)],
        "target": [(.025, 71, .43, .75), (.215, 76, .68, 1)],
        "full": [(.025, 64, .42, .57), (.170, 68, .44, .66),
                 (.315, 71, .47, .78), (.470, 76, .78, 1), (.470, 64, .75, .16)],
    },
}

PROFILES = {
    "b": dict(attack=.018, decay=3.6, bend=-.65, bend_time=.060,
              reflections=((.061, .09), (.117, .045), (.183, .022))),
    "c": dict(attack=.013, decay=4.1, bend=.10, bend_time=.035,
              reflections=((.047, .08), (.109, .047), (.173, .025))),
    "d": dict(attack=.027, decay=3.1, bend=-.30, bend_time=.075,
              reflections=((.071, .08), (.139, .045), (.219, .025))),
    "e": dict(attack=.010, decay=2.9, bend=-.16, bend_time=.032,
              reflections=((.049, .07), (.101, .027))),
    "f": dict(attack=.035, decay=3.4, bend=-.20, bend_time=.070,
              reflections=((.053, .08), (.113, .05), (.191, .028))),
}


def note(voice, midi, duration):
    profile = PROFILES[voice]
    frequency = 440 * 2 ** ((midi - 69) / 12)
    bend = 2 ** (profile["bend"] / 12) - 1
    bend_time = profile["bend_time"]
    decay_time = duration / profile["decay"]
    samples = []
    for index in range(round(duration * SAMPLE_RATE)):
        time = index / SAMPLE_RATE
        # Integrate the bend so its instantaneous frequency converges smoothly.
        phase_time = time + bend * bend_time * (1 - math.exp(-time / bend_time))
        phase = TAU * frequency * phase_time
        attack = math.sin(min(time / profile["attack"], 1) * math.pi / 2) ** 2
        release = .5 - .5 * math.cos(math.pi * min((duration - time) / .065, 1))
        envelope = attack * release * math.exp(-time / decay_time)
        if voice == "b":
            # Soft sine-FM surface; light detuning leaves a shifting halo.
            modulation = .40 * math.exp(-time / .16) * math.sin(phase * 2)
            value = (math.sin(phase + modulation)
                     + .12 * math.sin(phase * 1.004)
                     + .065 * math.exp(-time / .23) * math.sin(phase * 3))
        elif voice == "c":
            # Sparse high partials, not a metallic hit or a piercing alarm.
            value = (math.sin(phase)
                     + .20 * math.exp(-time / .25) * math.sin(phase * 2.003)
                     + .09 * math.exp(-time / .17) * math.sin(phase * 3.006)
                     + .065 * math.exp(-time / .33) * math.sin(phase * 1.498))
        elif voice == "d":
            modulation = .55 * math.exp(-time / .24) * math.sin(phase)
            value = (math.sin(phase + modulation)
                     + .24 * math.sin(phase * .5)
                     + .16 * math.exp(-time / .23) * math.sin(phase * 2)
                     + .045 * math.sin(phase * .997))
        elif voice == "e":
            # Gentle amplitude motion, never chopped hard on/off.
            breathing = .91 + .09 * math.cos(TAU * 10 * time)
            modulation = .26 * math.exp(-time / .12) * math.sin(phase * 3)
            value = breathing * (math.sin(phase + modulation)
                                 + .10 * math.exp(-time / .20) * math.sin(phase * 2))
        else:
            # Airy octave bloom without white-noise hiss or a long wash.
            bloom = (1 - math.exp(-time / .045)) * math.exp(-time / .32)
            value = (math.sin(phase)
                     + .16 * math.sin(phase * .998)
                     + .15 * bloom * math.sin(phase * 2.002)
                     + .07 * bloom * math.sin(phase * 3)
                     + .035 * bloom * math.sin(phase * 4.006))
        samples.append(value * envelope)
    return samples


def render_space(voice, kind):
    score = SCORES[voice][kind]
    reflections = PROFILES[voice]["reflections"]
    duration = max(start + length for start, _, length, _ in score) + reflections[-1][0] + .060
    samples = [0.0] * math.ceil(duration * SAMPLE_RATE)
    for start, pitch, length, amplitude in score:
        rendered = note(voice, pitch, length)
        for delay, strength in ((0, 1), *reflections):
            offset = round((start + delay) * SAMPLE_RATE)
            for index, sample in enumerate(rendered):
                samples[offset + index] += amplitude * strength * sample

    window = round(.1 * SAMPLE_RATE)
    loudest = max(
        math.sqrt(sum(value * value for value in samples[i:i + window]) / window)
        for i in range(0, len(samples) - window + 1, window // 4)
    )
    peak = max(abs(value) for value in samples)
    # Same loudest-window target as A. Conservative peak headroom prevents jumps.
    gain = min(10 ** (-18.5 / 20) / loudest, 10 ** (-8 / 20) / peak)
    return [sample * gain for sample in samples]


def read_pcm(path):
    with wave.open(str(path), "rb") as source:
        assert source.getnchannels() == 1 and source.getsampwidth() == 2
        assert source.getframerate() == SAMPLE_RATE
        count = source.getnframes()
        values = struct.unpack(f"<{count}h", source.readframes(count))
    assert values[0] == values[-1] == 0
    return [value / 32768 for value in values]


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def make_page(report, samplers):
    page = make_audition_sheet(report, STYLES, LABELS)
    page = page.replace("Better Battery — sound options", "Better Battery — space candidates")
    page = page.replace("Better Battery sound options", "Better Battery · space candidates")
    page = page.replace(
        "Five styles for each alert. Start with a comfortable volume.\n"
        "Choose one family or mix your favorites. Playing a tone stops the previous one.",
        "Candidate A is your selected 2B+ set. B–F are five new space-inspired families. "
        "Each set plays low → target → full. Low descends; target arrives; full resolves. "
        "Start at a comfortable volume. Playing a tone stops the previous one."
    )
    for key, label, description in STYLES:
        item = samplers[key]
        original = f"<span>{description}</span>"
        page = page.replace(
            original,
            original + f'<span class="set-label">Hear the set · low → target → full</span>'
            f'<audio controls preload="none" aria-label="{label}: complete set" '
            f'src="{item["file"]}"></audio>'
        )
    page = page.replace(
        "<table><thead>",
        '<p><a href="../refinements/">Earlier felt comparisons</a></p><table><thead>'
    )
    page = page.replace("max-width: 1120px", "max-width: 1240px")
    page = page.replace("tbody th { min-width: 170px; max-width: 220px; }",
                        "tbody th { min-width: 220px; max-width: 270px; }\n"
                        ".set-label { padding-top: 10px; }\n"
                        "tbody th audio { margin-top: 8px; }\n"
                        "tbody tr:first-child { background: #8881; }")
    return page


def main():
    sources = {kind: REFERENCE / f"{kind}-felt-balanced.wav" for kind, _, _ in KINDS}
    missing = [str(path) for path in sources.values() if not path.exists()]
    if missing:
        raise SystemExit("Missing Candidate A source files:\n" + "\n".join(missing))
    OUTPUT.mkdir(parents=True, exist_ok=True)
    report = []
    samplers = {}
    for (key, label, _), letter in zip(STYLES, LABELS):
        sequence = [0.0] * round(.25 * SAMPLE_RATE)
        timeline = []
        for kind, title, _ in KINDS:
            path = OUTPUT / f"{key}-{kind}.wav"
            if key == "a":
                # Preserve A as exact source bytes, not a re-render or conversion.
                shutil.copyfile(sources[kind], path)
                assert sha256(path) == sha256(sources[kind])
                samples = read_pcm(path)
                item = dict(file=path.name, seconds=round(len(samples) / SAMPLE_RATE, 3),
                            peak_dbfs=round(20 * math.log10(max(abs(x) for x in samples)), 2),
                            sample_rate=SAMPLE_RATE, channels=1, bits=16)
            else:
                samples = render_space(key, kind)
                item = write_wav(path, samples)
            assert .65 <= item["seconds"] <= 1.7
            assert item["peak_dbfs"] < -8
            item.update(kind=kind, option=letter, style=key, name=label, sha256=sha256(path))
            report.append(item)
            timeline.append(dict(kind=kind, starts_at=round(len(sequence) / SAMPLE_RATE, 3)))
            sequence.extend(samples)
            sequence.extend([0.0] * round(.85 * SAMPLE_RATE))
        sampler = write_wav(OUTPUT / f"{key}-low-target-full.wav", sequence)
        sampler["timeline"] = timeline
        samplers[key] = sampler
        print(f'{label}: ' + ", ".join(
            f'{item["kind"]} {item["seconds"]:.3f}s' for item in report if item["style"] == key
        ), flush=True)
    manifest = dict(reference="A is byte-identical to 2B+ / felt-balanced",
                    tones=report, sets=samplers)
    (OUTPUT / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    (OUTPUT / "index.html").write_text(make_page(report, samplers))
    print(f"Created 15 new tones, preserved 3 reference tones, and rendered 6 set samplers.\n"
          f"Audition page: {OUTPUT / 'index.html'}")


if __name__ == "__main__":
    main()
