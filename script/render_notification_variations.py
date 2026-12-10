#!/usr/bin/env python3
"""Render five audition options per battery alert, plus numbered samplers.

    python3 script/render_notification_variations.py

Option 1 retains the original glass-chime score and timbre. Options 2–5 explore
felt, droplets, compact digital tones, and bells. No source recordings are used.
"""

import json
from pathlib import Path

from render_notification_tones import ROOT, SAMPLE_RATE, SCORES, render, write_wav


OUTPUT = ROOT / "outputs/sound-studies/five-options"
STYLES = [
    ("glass", "Original glass", "The first set: soft, clear chimes."),
    ("felt", "Warm felt", "Lower, rounder notes with a cushioned attack."),
    ("droplet", "Droplets", "Light, rounded tones with a subtle pitch bend."),
    ("digital", "Soft digital", "Short, clean electronic notes."),
    ("bell", "Gentle bell", "Richer overtones and a longer ringing finish."),
]
KINDS = [
    ("low", "Low battery", "01-low-battery"),
    ("target", "Target reached", "02-target-reached"),
    ("full", "100% full", "03-fully-charged"),
]

# Each note: onset, MIDI pitch, duration, amplitude, brightness.
VARIATIONS = {
    "felt": {
        "low": [
            (.025, 69, .38, .76, .5), (.245, 65, .42, .84, .45),
            (.485, 62, .64, 1, .4),
        ],
        "target": [
            (.025, 69, .43, .76, .6), (.265, 74, .71, 1, .65),
        ],
        "full": [
            (.025, 62, .43, .60, .55), (.205, 66, .46, .68, .6),
            (.385, 69, .49, .78, .65), (.585, 74, .88, 1, .7),
            (.590, 62, .82, .18, .4),
        ],
    },
    "droplet": {
        "low": [
            (.025, 79, .30, .78, .6), (.185, 76, .34, .87, .55),
            (.385, 72, .51, 1, .45),
        ],
        "target": [
            (.025, 76, .34, .73, .7), (.205, 79, .60, 1, .78),
        ],
        "full": [
            (.025, 72, .33, .56, .60), (.155, 76, .36, .66, .65),
            (.285, 79, .40, .78, .70), (.455, 84, .75, 1, .8),
            (.465, 72, .63, .17, .4),
        ],
    },
    "digital": {
        "low": [
            (.025, 76, .17, .82, .6), (.250, 69, .29, 1, .55),
        ],
        "target": [
            (.025, 74, .17, .78, .6), (.165, 81, .34, 1, .6),
        ],
        "full": [
            (.025, 74, .18, .58, .6), (.135, 78, .18, .66, .6),
            (.245, 81, .20, .78, .6), (.385, 86, .44, 1, .6),
        ],
    },
    "bell": {
        "low": [
            (.025, 76, .52, .79, .55), (.325, 71, .83, 1, .4),
        ],
        "target": [
            (.025, 72, .54, .72, .65), (.295, 79, .91, 1, .7),
        ],
        "full": [
            (.025, 72, .54, .53, .55), (.205, 76, .56, .63, .60),
            (.385, 79, .62, .76, .65), (.605, 84, 1.12, 1, .72),
            (.613, 72, 1.08, .22, .4),
        ],
    },
}


def make_audition_sheet(report, styles=None, option_labels=None):
    """A local, self-contained index; audio files live beside this document."""
    rows = []
    for number, (voice, label, description) in enumerate(styles or STYLES, 1):
        option = option_labels[number - 1] if option_labels else str(number)
        cells = []
        for kind, title, _ in KINDS:
            item = next(x for x in report if x["style"] == voice and x["kind"] == kind)
            cells.append(
                f'<td><span class="mobile-label">{title}</span>'
                f'<audio controls preload="none" aria-label="{title}, option {option}: {label}" '
                f'src="{item["file"]}"></audio>'
                f'<a href="{item["file"]}" download>Download · {item["seconds"]:.2f}s</a></td>'
            )
        rows.append(
            f'<tr><th scope="row"><strong>{option}. {label}</strong>'
            f'<span>{description}</span></th>{"".join(cells)}</tr>'
        )
    return """<!doctype html>
<html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Better Battery — sound options</title>
<style>
:root { color-scheme: light dark; font-family: system-ui, sans-serif; }
body { margin: auto; padding: 36px 24px; max-width: 1120px; }
h1 { margin: 0 0 8px; font-size: 28px; letter-spacing: -.5px; }
p { line-height: 1.5; opacity: .75; max-width: 760px; }
table { border-collapse: collapse; width: 100%; margin-top: 28px; }
th, td { text-align: left; padding: 22px 16px; border-bottom: 1px solid #8884; }
thead th { font-size: 15px; }
tbody th { min-width: 170px; max-width: 220px; }
tbody th span { display: block; font-size: 13px; font-weight: 400; opacity: .7;
  margin-top: 6px; line-height: 1.5; }
audio { display: block; width: 100%; min-width: 220px; height: 40px; }
a { display: block; color: inherit; font-size: 12px; margin-top: 8px; opacity: .7; }
.mobile-label { display: none; }
@media(max-width: 850px) {
  thead { display: none; }
  table, tbody, tr, th, td { display: block; }
  tr { border-bottom: 1px solid #8886; padding-bottom: 18px; }
  th, td { border: 0; padding: 10px 0; }
  tbody th { max-width: none; padding-top: 24px; }
  .mobile-label { display: block; margin-bottom: 8px; font-size: 14px; }
}
</style>
<h1>Better Battery sound options</h1>
<p>Five styles for each alert. Start with a comfortable volume.
Choose one family or mix your favorites. Playing a tone stops the previous one.</p>
<table><thead><tr><th>Style</th><th>Low battery</th><th>Target reached</th>
<th>100% full</th></tr></thead><tbody>""" + "".join(rows) + """</tbody></table>
<script>
document.addEventListener('play', event => {
  if (event.target.tagName !== 'AUDIO') return;
  document.querySelectorAll('audio').forEach(audio => {
    if (audio !== event.target) { audio.pause(); audio.currentTime = 0; }
  });
}, true);
</script></html>
"""


def main():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    report = []
    for kind, title, original_key in KINDS:
        sampler = [0.0] * round(.25 * SAMPLE_RATE)
        timeline = []
        for number, (voice, label, _) in enumerate(STYLES, 1):
            score = SCORES[original_key] if voice == "glass" else VARIATIONS[voice][kind]
            samples = render(score, voice)
            name = f"{kind}-{number}-{voice}.wav"
            item = write_wav(OUTPUT / name, samples)
            item.update(kind=kind, option=number, style=voice, name=label)
            report.append(item)
            timeline.append({
                "option": number, "name": label,
                "starts_at": round(len(sampler) / SAMPLE_RATE, 3),
            })
            sampler.extend(samples)
            sampler.extend([0.0] * round(1.05 * SAMPLE_RATE))
        write_wav(OUTPUT / f"{kind}-sampler-1-to-5.wav", sampler)
        print(f"{title}: {json.dumps(timeline)}")
    (OUTPUT / "manifest.json").write_text(json.dumps(report, indent=2) + "\n")
    (OUTPUT / "index.html").write_text(make_audition_sheet(report))
    print(f"Created {len(report)} tones and 3 samplers in {OUTPUT}")
    print(f"Duration range: {min(x['seconds'] for x in report)}–"
          f"{max(x['seconds'] for x in report)} seconds")
    print(f"Peak range: {min(x['peak_dbfs'] for x in report)}–"
          f"{max(x['peak_dbfs'] for x in report)} dBFS")


if __name__ == "__main__":
    main()
