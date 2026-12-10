#!/usr/bin/env python3
"""Three original personal-audio-inspired refinements of selected Candidate L.

    python3 script/render_notification_finalists.py

Audition only: no app changes, no Apple sound recordings, samples or melodies.
The prior L files are copied exactly for direct comparison.
"""

import json
import math
import shutil

from render_notification_tones import ROOT, SAMPLE_RATE, write_wav
from render_notification_variations import KINDS, make_audition_sheet
from render_notification_space_candidates import read_pcm, sha256


OUTPUT = ROOT / "outputs/sound-studies/five-options/finalists"
REFERENCE = ROOT / "outputs/sound-studies/five-options/macintosh"
TAU = 2 * math.pi
STYLES = [
    ("l", "Quiet precision · reference", "The selected L set, preserved exactly."),
    ("l1", "Precision", "Closest to L: smooth, focused tones with a rounded attack and a distinct full-charge opening."),
    ("l2", "Porcelain", "Lower and warmer, with softly cushioned notes and a fuller, gently resolved finish."),
    ("l3", "Essential", "A spare two-note target cue; a wider, more open resolution for full charge."),
]
LABELS = ["L", "L1", "L2", "L3"]

# onset, MIDI pitch, duration, amplitude, brightness.
# Low cues retain a deliberate pause, and a second note at least as long as L's.
SCORES = {
    "l1": {
        "low": [(.025, 69, .23, .78, .42), (.305, 65, .38, 1, .23)],
        "target": [(.025, 69, .18, .64, .48), (.165, 74, .36, 1, .62)],
        "full": [(.025, 62, .23, .59, .38),
                 (.195, 74, .54, 1, .68), (.195, 78, .50, .29, .46),
                 (.195, 62, .52, .19, .28)],
    },
    "l2": {
        "low": [(.025, 67, .25, .78, .36), (.325, 64, .41, 1, .21)],
        "target": [(.025, 67, .21, .64, .42), (.185, 72, .39, 1, .56)],
        "full": [(.025, 67, .23, .58, .36),
                 (.210, 72, .58, 1, .64), (.210, 76, .54, .31, .45),
                 (.210, 60, .56, .22, .25)],
    },
    "l3": {
        "low": [(.025, 69, .22, .77, .40), (.315, 65, .37, 1, .22)],
        "target": [(.025, 69, .17, .64, .45), (.155, 71, .33, 1, .58)],
        "full": [(.025, 69, .20, .56, .38),
                 (.205, 74, .50, 1, .66), (.205, 78, .46, .28, .45),
                 (.205, 62, .48, .19, .25)],
    },
}
PROFILES = {
    "l1": dict(attack=.013, decay=3.2, release=.060,
               reflections=((.021, .026), (.043, .009))),
    "l2": dict(attack=.016, decay=3.1, release=.065,
               reflections=((.025, .032), (.051, .012))),
    "l3": dict(attack=.010, decay=3.4, release=.055,
               reflections=((.017, .019), (.037, .006))),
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
        if voice == "l1":
            # A modest transient shift settles into a clear sine body. No
            # audible swoosh, metallic ring, wide chorus or hard click.
            settling = -.002 * .022 * (1 - math.exp(-time / .022))
            body = TAU * frequency * (time + settling)
            value = (math.sin(body)
                     + .13 * brightness * math.exp(-time / .080) * math.sin(phase * 2)
                     + .10 * brightness * math.exp(-time / .020) * math.sin(phase * 3.18)
                     + .022 * brightness * math.exp(-time / .012) * math.sin(phase * 4.71))
        elif voice == "l2":
            # A small harmonic cushion gives warmth without sub-bass, hiss,
            # or detuning that would make an earbud-like cue feel unstable.
            value = (math.sin(phase)
                     + .17 * brightness * math.exp(-time / .12) * math.sin(phase * 2)
                     + .075 * brightness * math.exp(-time / .095) * math.sin(phase * 3)
                     + .065 * brightness * math.exp(-time / .018) * math.sin(phase * 3.37))
        else:
            # The sparsest voice: restrained sine pair and a tiny, damped
            # tactile attack. The music is in the interval, not a rich timbre.
            value = (math.sin(phase)
                     + .065 * brightness * math.exp(-time / .060) * math.sin(phase * 2)
                     + .105 * brightness * math.exp(-time / .014) * math.sin(phase * 3.63))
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
    # Same comparison level as L, and generous headroom for comfortable audition.
    gain = min(10 ** (-18.5 / 20) / loudest, 10 ** (-8 / 20) / peak)
    return [sample * gain for sample in samples]


def page(report, samplers):
    html = make_audition_sheet(report, STYLES, LABELS)
    html = html.replace("Better Battery — sound options", "Better Battery — final sound candidates")
    html = html.replace("Better Battery sound options", "Better Battery · final sound candidates")
    html = html.replace(
        "Five styles for each alert. Start with a comfortable volume.\n"
        "Choose one family or mix your favorites. Playing a tone stops the previous one.",
        "Three refinements of L, with a soft, personal-audio feel. Each set plays "
        "low → target → full. L stays unchanged for reference. Original designs, "
        "not Apple sounds or samples. Start at a comfortable volume. "
        "Playing a tone stops the previous one."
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
        '<p><a href="../macintosh/">Earlier Macintosh concepts · A, J, K, L</a></p><table><thead>'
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
    sources = [REFERENCE / f"l-{kind}.wav" for kind, _, _ in KINDS]
    sources.append(REFERENCE / "l-low-target-full.wav")
    if not all(path.exists() for path in sources):
        raise SystemExit("Missing selected Candidate L reference files.")
    OUTPUT.mkdir(parents=True, exist_ok=True)
    report, samplers = [], {}
    for (voice, name, _), label in zip(STYLES, LABELS):
        sequence = [0.0] * round(.25 * SAMPLE_RATE)
        timeline = []
        if voice != "l":
            low, target, full = (SCORES[voice][kind] for kind in ("low", "target", "full"))
            assert low[0][1] > low[1][1] and low[1][0] - low[0][0] >= .275
            assert low[1][2] >= .36
            assert target[0][1] < target[1][1]
            assert full[1][2] > target[1][2] and len(full) > len(target)
        for kind, _, _ in KINDS:
            destination = OUTPUT / f"{voice}-{kind}.wav"
            if voice == "l":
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
            assert .45 <= item["seconds"] <= 1.1 and item["peak_dbfs"] < -8
            assert all(math.isfinite(sample) for sample in samples)
            item.update(kind=kind, option=label, style=voice, name=name, sha256=sha256(destination))
            report.append(item)
            timeline.append(dict(kind=kind, starts_at=round(len(sequence) / SAMPLE_RATE, 3)))
            sequence.extend(samples)
            sequence.extend([0.0] * round(.85 * SAMPLE_RATE))
        set_path = OUTPUT / f"{voice}-low-target-full.wav"
        if voice == "l":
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
        reference="L individual tones and sampler are unchanged from the Macintosh audition.",
        provenance="Original synthesis; no Apple recordings, sound files or samples.",
        tones=report, sets=samplers), indent=2) + "\n")
    print(f"Created nine new tones and three new set samplers; preserved Candidate L.\n"
          f"Audition page: {OUTPUT / 'index.html'}")


if __name__ == "__main__":
    main()
