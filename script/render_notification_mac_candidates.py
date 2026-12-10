#!/usr/bin/env python3
"""Original Macintosh-inspired audition concepts, not Apple sound recordings.

    python3 script/render_notification_mac_candidates.py

J: retro rounded mallets; K: 2010s-inspired glass; L: modern ceramic taps.
Each explores a distinct phrase as well as a distinct voice. No system sounds,
samples, existing melodies, or app settings are used or changed.
"""

import json
import math
import shutil

from render_notification_tones import ROOT, SAMPLE_RATE, write_wav
from render_notification_variations import KINDS, make_audition_sheet
from render_notification_space_candidates import read_pcm, sha256


OUTPUT = ROOT / "outputs/sound-studies/five-options/macintosh"
REFERENCE = ROOT / "outputs/sound-studies/five-options/space"
TAU = 2 * math.pi
STYLES = [
    ("a", "Warm felt · reference", "Candidate A, your selected 2B+ set, unchanged."),
    ("j", "Classic Macintosh · retro",
     "Hollow, rounded mallets. Friendly falling notes, an affirmative pair, and a small warm chord."),
    ("k", "Glass desktop · 2010s",
     "Polished glass with a soft resonant tail. A lower double tap, a bright arrival, and a fuller resolution."),
    ("l", "Quiet precision · modern",
     "Compact ceramic taps. A measured falling pair, a small upward click, and a gently blooming finish."),
]
LABELS = ["A", "J", "K", "L"]

# onset, MIDI pitch, duration, amplitude, brightness.
# Full cues use a compact resolved voicing rather than the earlier four-note run.
SCORES = {
    "j": {
        "low": [(.025, 72, .29, .78, .55), (.305, 67, .46, 1, .35)],
        "target": [(.025, 67, .25, .72, .60), (.195, 72, .42, 1, .72)],
        "full": [(.025, 67, .28, .61, .60),
                 (.205, 72, .61, 1, .80), (.205, 64, .59, .38, .55),
                 (.205, 60, .59, .24, .45)],
    },
    "k": {
        "low": [(.025, 76, .34, .78, .55), (.285, 72, .52, 1, .32)],
        "target": [(.025, 72, .30, .72, .65), (.175, 79, .55, 1, .85)],
        "full": [(.025, 72, .31, .60, .65),
                 (.190, 79, .73, 1, .90), (.190, 76, .68, .34, .70),
                 (.190, 60, .68, .20, .40)],
    },
    "l": {
        "low": [(.025, 69, .21, .78, .45), (.285, 65, .36, 1, .25)],
        "target": [(.025, 69, .16, .62, .50), (.145, 74, .33, 1, .65)],
        "full": [(.025, 69, .19, .58, .45),
                 (.175, 74, .49, 1, .70), (.175, 78, .43, .23, .48),
                 (.175, 62, .47, .20, .30)],
    },
}
PROFILES = {
    "j": dict(attack=.010, decay=3.7, release=.060,
              reflections=((.027, .045), (.059, .018))),
    "k": dict(attack=.007, decay=4.2, release=.070,
              reflections=((.037, .085), (.071, .045), (.119, .021))),
    "l": dict(attack=.012, decay=3.5, release=.055,
              reflections=((.019, .025), (.041, .009))),
}


def note(voice, pitch, duration, brightness):
    profile = PROFILES[voice]
    frequency = 440 * 2 ** ((pitch - 69) / 12)
    samples = []
    for index in range(round(duration * SAMPLE_RATE)):
        time = index / SAMPLE_RATE
        phase = TAU * frequency * time
        attack = math.sin(min(time / profile["attack"], 1) * math.pi / 2) ** 2
        release = .5 - .5 * math.cos(math.pi * min((duration - time) / profile["release"], 1))
        envelope = attack * release * math.exp(-time / (duration / profile["decay"]))
        if voice == "j":
            # Hollow, friendly mallet rather than the previous arcade pulse.
            # The even/odd mix becomes rounder as the attack fades.
            modulation = .46 * brightness * math.exp(-time / .055) * math.sin(phase * 2)
            value = (math.sin(phase + modulation)
                     + .23 * brightness * math.exp(-time / .11) * math.sin(phase * 3)
                     + .065 * brightness * math.exp(-time / .07) * math.sin(phase * 5)
                     + .085 * math.exp(-time / .19) * math.sin(phase * 2))
        elif voice == "k":
            # Original modal glass strike. Inharmonic upper modes are quiet
            # and short-lived so the pitched, consonant body remains clear.
            value = (math.sin(phase)
                     + .27 * brightness * math.exp(-time / .15) * math.sin(phase * 2.013)
                     + .12 * brightness * math.exp(-time / .075) * math.sin(phase * 2.756)
                     + .085 * brightness * math.exp(-time / .11) * math.sin(phase * 4.071)
                     + .035 * brightness * math.exp(-time / .045) * math.sin(phase * 5.43)
                     + .055 * math.sin(phase * .9985))
        else:
            # Small, damped ceramic attack over a soft sine body. No noisy
            # click, bass thump, sweeping effect, or long reverb.
            settling = .0015 * .018 * (1 - math.exp(-time / .018))
            settled_phase = TAU * frequency * (time + settling)
            value = (math.sin(settled_phase)
                     + .10 * brightness * math.exp(-time / .065) * math.sin(phase * 2)
                     + .16 * brightness * math.exp(-time / .018) * math.sin(phase * 3.42)
                     + .035 * brightness * math.exp(-time / .011) * math.sin(phase * 5.18))
        samples.append(value * envelope)
    return samples


def render(voice, kind):
    score = SCORES[voice][kind]
    reflections = PROFILES[voice]["reflections"]
    duration = max(start + length for start, _, length, _, _ in score) + reflections[-1][0] + .060
    samples = [0.0] * math.ceil(duration * SAMPLE_RATE)
    for start, pitch, length, amplitude, brightness in score:
        rendered = note(voice, pitch, length, brightness)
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
    # Match reference A's loudest 100 ms RMS, with conservative peak headroom.
    gain = min(10 ** (-18.5 / 20) / loudest, 10 ** (-8 / 20) / peak)
    return [sample * gain for sample in samples]


def page(report, samplers):
    html = make_audition_sheet(report, STYLES, LABELS)
    html = html.replace("Better Battery — sound options", "Better Battery — Macintosh concepts")
    html = html.replace("Better Battery sound options", "Better Battery · Macintosh concepts")
    html = html.replace(
        "Five styles for each alert. Start with a comfortable volume.\n"
        "Choose one family or mix your favorites. Playing a tone stops the previous one.",
        "Three original concepts for a Mac: retro, 2010s, and modern. "
        "Each set plays low → target → full. Designed as system feedback, not a ringtone. "
        "Candidate A is unchanged. These are independent designs, not Apple sounds or samples. "
        "Start at a comfortable volume. Playing a tone stops the previous one."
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
        '<p><a href="../eighties/">Earlier ’80s sets · G–I</a>'
        '<a href="../space/">Space-inspired sets · B–F</a></p><table><thead>'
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
        raise SystemExit("Missing Candidate A reference files.")
    OUTPUT.mkdir(parents=True, exist_ok=True)
    report, samplers = [], {}
    for (voice, name, _), label in zip(STYLES, LABELS):
        sequence = [0.0] * round(.25 * SAMPLE_RATE)
        timeline = []
        if voice != "a":
            low, target, full = (SCORES[voice][kind] for kind in ("low", "target", "full"))
            assert low[0][1] > low[1][1] and low[1][0] - low[0][0] >= .25
            assert target[0][1] < target[1][1]
            assert full[1][1] > full[0][1] and full[1][2] > target[1][2]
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
            assert .45 <= item["seconds"] <= 1.4 and item["peak_dbfs"] < -8
            assert all(math.isfinite(sample) for sample in samples)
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
        provenance="Original synthesis; no Apple sounds, recordings, or samples.",
        tones=report, sets=samplers), indent=2) + "\n")
    print(f"Created nine new tones and three new set samplers; preserved Candidate A.\n"
          f"Audition page: {OUTPUT / 'index.html'}")


if __name__ == "__main__":
    main()
