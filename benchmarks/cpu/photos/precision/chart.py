"""Rebuild the latency versus strict ImageJ quality figure from the raw-score audit."""

import argparse
import csv
import math
from pathlib import Path

from policy import SIGMAS
from verify import check

BASE = Path(__file__).resolve().parents[3] / "results/cpu-precision"


def render(folder):
    with (folder / "quality.csv").open() as stream:
        scores = {
            (int(r["sigma"]), r["name"]): r
            for r in csv.DictReader(stream)
            if r["stage"] == "test" and r["target"] == "imagej"
        }
    groups = []
    for s, q in zip(SIGMAS, ("q4", "q8", "q8", "q16", "q16")):
        lines = []
        for name, title, color in (
            ("hb", "HB Default", "#476888"),
            (q, "OpenCV " + q, "#97501c"),
            ("precise", "HB Precise", "#007265"),
            ("imagej", "ImageJ", "#68519a"),
            ("imagej-tight", "ImageJ tight", "#8867ae"),
        ):
            row = scores[s, name]
            check(row["count"] == "300", "Photo count")
            lines.append((title, color, float(row["ms"]), int(row["no_loss"])))
        groups.append((s, lines))
    limit = math.ceil(max(ms for _, lines in groups for _, _, ms, _ in lines) / 20) * 20
    parts = [
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1050 796" role="img" aria-labelledby="title desc">',
        '<title id="title">Latency and per-photo accuracy on Intel Cascade Lake</title>',
        '<desc id="desc">Median single-thread time at five strengths and number of evaluation photos matching or beating standard ImageJ on all three sampled quality metrics.</desc>',
        '<rect width="1050" height="796" rx="12" fill="#f6f8fb"/>',
        '<g font-family="system-ui,sans-serif" fill="#162d46">',
    ]
    add = parts.append

    def label(x, y, text, size=15, weight=400, anchor="start", color="#162d46"):
        add(
            f'<text x="{x}" y="{y}" font-size="{size}" text-anchor="{anchor}" font-weight="{weight}" fill="{color}">{text}</text>'
        )

    label(25, 35, "Time per image and photos matching ImageJ", 25, 700)
    label(
        25,
        62,
        "300 opaque 1344 × 864 photos per strength   ·   Intel Cascade Lake   ·   Decoded pixels, one thread per call",
        16,
    )
    label(25, 98, "σ", 17, 700)
    label(92, 98, "Method", 16, 700)
    label(257, 98, "Median ms   ·   lower is better", 16, 700)
    label(685, 98, "No quality loss   ·   higher is better", 16, 700)
    for idx, (sigma, lines) in enumerate(groups):
        top = 113 + idx * 126
        add(f'<rect x="14" y="{top}" width="1022" height="120" rx="6" fill="#fff"/>')
        label(26, top + 66, sigma, 20, 700)
        for j, (name, color, ms, count) in enumerate(lines):
            y = top + 20 + j * 22
            weight = 700 if name == "HB Precise" else 500
            label(92, y, name, 15, weight, color=color)
            for x, w, fraction in [(257, 312, ms / limit), (685, 233, count / 300)]:
                add(
                    f'<rect x="{x}" y="{y - 11}" width="{w}" height="11" rx="2" fill="#ecf0f5"/>'
                )
                add(
                    f'<rect x="{x}" y="{y - 11}" width="{w * fraction:.2f}" height="11" rx="2" fill="{color}"/>'
                )
            label(639, y, f"{ms:.2f}", 15, weight, "end")
            label(1015, y, f"{count} / 300", 15, weight, "end")
    label(
        25,
        772,
        "No loss requires PSNR at least as high, with p99 and boundary error no higher than standard ImageJ.",
        15,
    )
    return "\n".join(parts + ["</g>", "</svg>", ""])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    dest = BASE / "comparison.svg"
    svg = render(BASE)
    if args.write:
        dest.write_text(svg)
    else:
        check(dest.read_text() == svg, "Outdated precision figure")
