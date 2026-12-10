#!/usr/bin/env python3
"""Render three original 1980s-inspired battery-sound families for audition.

    python3 script/render_notification_eighties_candidates.py

G: filtered, detuned analog synth; H: FM electric keys; I: retro-computer pulse.
No samples or existing melodies are used. App notification settings are untouched.
"""

import json
import math
import shutil

from render_notification_tones import ROOT, SAMPLE_RATE, write_wav
from render_notification_variations import KINDS, make_audition_sheet
from render_notification_space_candidates import read_pcm, sha256


OUTPUT = ROOT / "outputs/sound-studies/five-options/eighties"
REFERENCE = ROOT / "outputs/sound-studies/five-options/space"
TAU = 2 * math.pi
STYLES = [
    ("a", "Warm felt · reference A", "Your selected 2B+ set, preserved unchanged."),
    ("g", "Neon analog", "Warm detuned synth, a rounded filter sweep, and a little chorus."),
    ("h", "Crystal keys", "Glossy FM electric keys: bright at the front, soft at the finish."),
    ("i", "Pocket arcade", "Clean retro-computer pulses and a compact, upbeat completion cue."),
]
LABELS = ["A", "G", "H", "I"]

# onset, MIDI note, duration, relative amplitude.
SCORES = {
    "g": {
        "low": [(.025, 69, .42, .78), (.245, 65, .44, .86), (.480, 62, .59, 1)],
        "target": [(.025, 69, .39, .75), (.225, 74, .62, 1)],
        "full": [(.025, 62, .36, .58), (.165, 66, .38, .67),
                 (.305, 69, .40, .78), (.455, 74, .69, 1),
                 (.455, 66, .66, .20), (.455, 62, .66, .14)],
    },
    "h": {
        "low": [(.025, 76, .41, .78), (.245, 72, .45, .86), (.480, 69, .64, 1)],
        "target": [(.025, 67, .42, .76), (.225, 72, .68, 1)],
        "full": [(.025, 60, .39, .58), (.165, 64, .42, .67),
                 (.305, 67, .44, .78), (.455, 72, .76, 1),
                 (.455, 64, .72, .20), (.455, 60, .72, .14)],
    },
    "i": {
        "low": [(.025, 76, .25, .80), (.245, 72, .28, .88), (.480, 69, .43, 1)],
        "target": [(.025, 76, .23, .76), (.205, 81, .44, 1)],
        "full": [(.025, 69, .22, .58), (.155, 73, .23, .67),
                 (.285, 76, .24, .78), (.425, 81, .52, 1),
                 (.425, 69, .49, .16)],
    },
}

PROFILES = {
    "g": dict(attack=.018, decay=2.9, release=.075,
              reflections=((.055, .10), (.111, .055), (.177, .028))),
    "h": dict(attack=.010, decay=3.8, release=.065,
              reflections=((.063, .075), (.129, .04), (.195, .02))),
    "i": dict(attack=.007, decay=2.4, release=.055,
              reflections=((.071, .065), (.143, .025))),
}


def note(voice, pitch, duration):
    frequency = 440 * 2 ** ((pitch - 69) / 12)
    profile = PROFILES[voice]
    samples = []
    # Additive oscillators avoid the aliasing of a naive saw or square wave.
    harmonics = range(1, min(10, math.floor(.45 * SAMPLE_RATE / frequency) + 1))
    for index in range(round(duration * SAMPLE_RATE)):
        time = index / SAMPLE_RATE
        phase = TAU * frequency * time
        attack = math.sin(min(time / profile["attack"], 1) * math.pi / 2) ** 2
        release = .5 - .5 * math.cos(math.pi * min((duration - time) / profile["release"], 1))
        envelope = attack * release * math.exp(-time / (duration / profile["decay"]))
        if voice == "g":
            # Two slightly detuned, gently filtered saw-like voices. A short
            # filter-envelope bloom evokes analog polysynths, not a harsh buzzer.
            openness = .7 + 3.2 * (1 - math.exp(-time / .012)) * math.exp(-time / .15)
            chorus = .035 * math.sin(TAU * 1.15 * time)
            value = sum(
                math.exp(-(harmonic - 1) / openness) / harmonic
                * (.58 * math.sin(phase * harmonic * .9978)
                   + .42 * math.sin(phase * harmonic * 1.0022 + harmonic * chorus))
                for harmonic in harmonics
            )
            value += .09 * math.sin(phase * .5)
        elif voice == "h":
            # A pronounced, quickly decaying FM attack leaves a rounded
            # electric-piano fundamental. A quieter tine adds 80s digital gloss.
            body_modulation = (1.25 * math.exp(-time / .085) + .10) * math.sin(phase)
            tine_modulation = .65 * math.exp(-time / .14) * math.sin(phase * 3)
            value = (math.sin(phase + body_modulation)
                     + .19 * math.exp(-time / .22) * math.sin(phase * 2 + tine_modulation)
                     + .055 * math.exp(-time / .11) * math.sin(phase * 3.995)
                     + .065 * math.sin(phase * 1.0015))
        else:
            # Band-limited pulse/triangle mixture rather than bit-crushed noise.
            # Smooth envelopes retain the computer-console character without clicks.
            vibrato = .018 * (1 - math.exp(-time / .12)) * math.sin(TAU * 5 * time)
            chip_phase = phase + vibrato
            pulse = sum(math.sin(chip_phase * harmonic) / harmonic
                        * math.exp(-(harmonic - 1) / 5)
                        for harmonic in harmonics if harmonic % 2)
            triangle = sum(((-1) ** ((harmonic - 1) // 2))
                           * math.sin(chip_phase * harmonic) / harmonic ** 2
                           for harmonic in harmonics if harmonic % 2)
            value = .38 * pulse + .62 * triangle
        samples.append(value * envelope)
    return samples


def render(voice, kind):
    score = SCORES[voice][kind]
    reflections = PROFILES[voice]["reflections"]
    duration = max(start + length for start, _, length, _ in score) + reflections[-1][0] + .06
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
    gain = min(10 ** (-18.5 / 20) / loudest, 10 ** (-8 / 20) / peak)
    return [sample * gain for sample in samples]


def page(report, samplers):
    html = make_audition_sheet(report, STYLES, LABELS)
    html = html.replace("Better Battery — sound options", "Better Battery — 80s candidates")
    html = html.replace("Better Battery sound options", "Better Battery · ’80s candidates")
    html = html.replace(
        "Five styles for each alert. Start with a comfortable volume.\n"
        "Choose one family or mix your favorites. Playing a tone stops the previous one.",
        "Three new families: G–I. Each set plays low → target → full. "
        "Low descends, target arrives, and full resolves. Candidate A stays unchanged "
        "for comparison. Start at a comfortable volume. Playing a tone stops the previous one."
    )
    for key, name, description in STYLES:
        html = html.replace(
            f"<span>{description}</span>",
            f'<span>{description}</span><span class="set-label">Hear the set · low → target → full</span>'
            f'<audio controls preload="none" aria-label="{name}: complete set" '
            f'src="{samplers[key]["file"]}"></audio>'
        )
    html = html.replace(
        "<table><thead>",
        '<p><a href="../space/">Compare Candidates A–F · space-inspired sets</a></p><table><thead>'
    )
    html = html.replace("max-width: 1120px", "max-width: 1240px")
    html = html.replace(
        "tbody th { min-width: 170px; max-width: 220px; }",
        "tbody th { min-width: 220px; max-width: 270px; }\n"
        ".set-label { padding-top: 10px; }\n"
        "tbody th audio { margin-top: 8px; }\n"
        "tbody tr:first-child { background: #8881; }"
    )
    return html


def main():
    sources = [REFERENCE / f"a-{kind}.wav" for kind, _, _ in KINDS]
    sources.append(REFERENCE / "a-low-target-full.wav")
    if not all(path.exists() for path in sources):
        raise SystemExit("Render the space candidates first to preserve reference A.")
    OUTPUT.mkdir(parents=True, exist_ok=True)
    report, samplers = [], {}
    for (voice, name, _), label in zip(STYLES, LABELS):
        sequence = [0.0] * round(.25 * SAMPLE_RATE)
        timeline = []
        if voice != "a":
            pitches = [pitch for _, pitch, _, _ in SCORES[voice]["low"]]
            assert pitches == sorted(pitches, reverse=True) and len(set(pitches)) == 3
            assert SCORES[voice]["target"][1][1] > SCORES[voice]["target"][0][1]
            rising = [pitch for _, pitch, _, _ in SCORES[voice]["full"][:4]]
            assert rising == sorted(rising) and len(set(rising)) == 4
        for kind, _, _ in KINDS:
            destination = OUTPUT / f"{voice}-{kind}.wav"
            if voice == "a":
                original = REFERENCE / destination.name
                shutil.copyfile(original, destination)
                assert sha256(destination) == sha256(original)
                samples = read_pcm(destination)
                item = dict(file=destination.name, seconds=round(len(samples) / SAMPLE_RATE, 3),
                            peak_dbfs=round(20 * math.log10(max(abs(x) for x in samples)), 2),
                            sample_rate=SAMPLE_RATE, channels=1, bits=16)
            else:
                samples = render(voice, kind)
                item = write_wav(destination, samples)
            assert .65 <= item["seconds"] <= 1.7 and item["peak_dbfs"] < -8
            item.update(kind=kind, option=label, style=voice, name=name, sha256=sha256(destination))
            report.append(item)
            timeline.append(dict(kind=kind, starts_at=round(len(sequence) / SAMPLE_RATE, 3)))
            sequence.extend(samples)
            sequence.extend([0.0] * round(.85 * SAMPLE_RATE))
        set_path = OUTPUT / f"{voice}-low-target-full.wav"
        if voice == "a":
            shutil.copyfile(REFERENCE / set_path.name, set_path)
            assert sha256(set_path) == sha256(REFERENCE / set_path.name)
            sampler = dict(file=set_path.name, seconds=round(len(read_pcm(set_path)) / SAMPLE_RATE, 3))
        else:
            sampler = write_wav(set_path, sequence)
        sampler["timeline"] = timeline
        samplers[voice] = sampler
        print(f'{label} · {name}: ' + ", ".join(
            f'{item["kind"]} {item["seconds"]:.3f}s'
            for item in report if item["style"] == voice
        ), flush=True)
    (OUTPUT / "index.html").write_text(page(report, samplers))
    (OUTPUT / "manifest.json").write_text(json.dumps(dict(
        reference="A individual tones and sampler are unchanged from the space audition.",
        tones=report, sets=samplers), indent=2) + "\n")
    print(f"Created nine new tones and three new set samplers; preserved Candidate A.\n"
          f"Audition page: {OUTPUT / 'index.html'}")


if __name__ == "__main__":
    main()
