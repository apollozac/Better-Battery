#!/usr/bin/env python3
"""Tighten felt pacing while retaining its pitches, soft attack, and partials."""

import json

from render_notification_tones import ROOT, SAMPLE_RATE, render, write_wav
from render_notification_variations import KINDS, VARIATIONS, make_audition_sheet


OUTPUT = ROOT / "outputs/sound-studies/five-options/refinements"
OPTIONS = [
    ("felt-balanced", "Warm felt · adjusted low", "2B with more space between the low-battery notes. Target and full retain 2B timing."),
    ("felt-original", "Original warm felt", "Option 2, unchanged for comparison."),
    ("felt-tight", "Warm felt · tighter", "25% shorter note spacing with a slightly shorter tail."),
    ("felt-brisk", "Warm felt · brisk", "40% shorter note spacing with a more compact tail."),
    ("digital", "Soft digital", "Option 4, unchanged for comparison."),
]
LABELS = ["2B+", "2", "2A", "2B", "4"]


def tighten(score, spacing, tail):
    # Re-compose the timing rather than speed up a recording: pitch and the
    # felt voice's 18 ms attack remain unchanged.
    first_onset = score[0][0]
    return [
        (first_onset + (start - first_onset) * spacing,
         midi, duration * tail, amplitude, brightness)
        for start, midi, duration, amplitude, brightness in score
    ]


def main():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    report = []
    recommended = [0.0] * round(.25 * SAMPLE_RATE)
    balanced = [0.0] * round(.25 * SAMPLE_RATE)
    for kind, title, _ in KINDS:
        scores = {
            # Keep the brisk voice's decay and release; slow only the low
            # phrase's note spacing, from .60 to .80 of the original score.
            "felt-balanced": tighten(
                VARIATIONS["felt"][kind], .80 if kind == "low" else .60, .72
            ),
            "felt-original": VARIATIONS["felt"][kind],
            "felt-tight": tighten(VARIATIONS["felt"][kind], .75, .85),
            "felt-brisk": tighten(VARIATIONS["felt"][kind], .60, .72),
            "digital": VARIATIONS["digital"][kind],
        }
        sampler = [0.0] * round(.25 * SAMPLE_RATE)
        for (key, name, _), label in zip(OPTIONS, LABELS):
            voice = "digital" if key == "digital" else "felt"
            samples = render(scores[key], voice)
            item = write_wav(OUTPUT / f"{kind}-{key}.wav", samples)
            item.update(kind=kind, option=label, style=key, name=name)
            report.append(item)
            sampler.extend(samples)
            sampler.extend([0.0] * round(1.0 * SAMPLE_RATE))
            if key == "felt-tight":
                recommended.extend(samples)
                recommended.extend([0.0] * round(.85 * SAMPLE_RATE))
            if key == "felt-balanced":
                balanced.extend(samples)
                balanced.extend([0.0] * round(.85 * SAMPLE_RATE))
        write_wav(OUTPUT / f"{kind}-comparison.wav", sampler)
        print(f"{title}: " + ", ".join(
            f'{item["option"]}: {item["seconds"]}s'
            for item in report if item["kind"] == kind
        ))
    write_wav(OUTPUT / "felt-tight-low-target-full.wav", recommended)
    write_wav(OUTPUT / "felt-balanced-low-target-full.wav", balanced)
    (OUTPUT / "manifest.json").write_text(json.dumps(report, indent=2) + "\n")
    page = make_audition_sheet(report, OPTIONS, LABELS)
    page = page.replace("Better Battery sound options", "Better Battery · felt refinements")
    page = page.replace(
        "Five styles for each alert. Start with a comfortable volume.\n"
        "Choose one family or mix your favorites. Playing a tone stops the previous one.",
        "Start with 2B+: the low-battery notes have more breathing room, "
        "with the target and full tones you liked from 2B. "
        "Earlier versions are below for comparison. "
        "Playing a tone stops the previous one."
    )
    page = page.replace(
        "<table><thead>",
        '<p><a href="../">Back to all five styles</a></p><table><thead>'
    )
    (OUTPUT / "index.html").write_text(page)
    print(f"Audition page: {OUTPUT / 'index.html'}")


if __name__ == "__main__":
    main()
