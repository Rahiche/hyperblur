"""Render paired speed ratios for the default filter from the checked tables."""

import argparse
import csv
import math
from pathlib import Path

from lineup import SIGMAS
from verify import check

BASE = Path(__file__).resolve().parents[3] / "results/cpu-rematch"


def series(path, stage=None):
    with path.open() as stream:
        return {
            (int(r["sigma"]), r["name"]): r
            for r in csv.DictReader(stream)
            if r["reference"] == "hb" and r.get("stage") == stage
        }


def render(folder):
    main = series(folder / "pairs.csv", "test")
    single = series(folder / "single.csv")
    cv = ("q4", "q8", "q8", "q16", "q16")
    grids = ("area4x4", "area8x8", "area8x8", "area16x16", "area16x16")
    left, right = [], []
    for s, name, grid in zip(SIGMAS, cv, grids):
        a, b, c = main[s, name], main[s, "imagej"], main[s, grid]
        check(all(x["both_strict"] == "1" for x in (a, b, c)), "Unmatched chart entry")
        left.append((a, b))
        right.append((c, single[s, grid]))
    parts = [
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1040 455" role="img" aria-labelledby="title desc">',
        '<title id="title">Default HyperBlur speed ratios on Intel Cascade Lake</title>',
        '<desc id="desc">OpenCV and ImageJ on the left. Specialized AVX2 on identical grids on the right. Points show paired medians with 95% photo-bootstrap intervals.</desc>',
        '<rect width="1040" height="455" rx="12" fill="#f8fafc"/>',
        '<g font-family="system-ui, sans-serif" fill="#172c44">',
    ]
    add = parts.append

    def label(x, y, text, size=14, bold=400, anchor="start", color="#172c44"):
        add(
            f'<text x="{x:.2f}" y="{y}" font-size="{size}" font-weight="{bold}" text-anchor="{anchor}" fill="{color}">{text}</text>'
        )

    label(24, 34, "Competitor time ÷ default HyperBlur time", 22, 700)
    label(24, 58, "Above 1× favors HyperBlur. Each panel has its own scale.", 15)
    specs = [
        (
            "OpenCV and ImageJ",
            left,
            ("OpenCV", "ImageJ"),
            ("#1766ab", "#974024"),
            (1, 2, 5, 10, 20, 50, 100),
        ),
        (
            "Specialized AVX2 on the same grid",
            right,
            ("Main run", "One worker"),
            ("#126e61", "#7752a2"),
            (0.8, 0.9, 1, 1.1, 1.2, 1.3, 1.4),
        ),
    ]
    for index, (title, data, keys, colors, ticks) in enumerate(specs):
        origin = 24 + index * 516
        label(origin, 96, title, 18, 650)
        for j, (key, color) in enumerate(zip(keys, colors)):
            x = origin + 7 + 142 * j
            add(f'<circle cx="{x}" cy="119" r="5" fill="{color}"/>')
            label(x + 11, 124, key, 14, 600, color=color)

        def scale(value, index=index):
            return value if index else math.log10(value)

        def pos(value, origin=origin, ticks=ticks):
            return (
                origin
                + 56
                + 341
                * (scale(value) - scale(ticks[0]))
                / (scale(ticks[-1]) - scale(ticks[0]))
            )

        for tick in ticks:
            x = pos(tick)
            color = "#6a7f96" if tick == 1 else "#d9e3ed"
            add(f'<path d="M{x:.2f} 140v225" stroke="{color}"/>')
            label(x, 385, f"{tick:g}×", 12, 600 if tick == 1 else 400, "middle")
        for i, (s, points) in enumerate(zip(SIGMAS, data)):
            y = 164 + 45 * i
            label(origin, y + 5, f"σ{s}", 14, 600)
            for j, (r, color) in enumerate(zip(points, colors)):
                v, lo, hi = (float(r[k]) for k in ("speed", "ci_low", "ci_high"))
                check(ticks[0] <= lo <= v <= hi <= ticks[-1], "Expand chart scale")
                mid = y + 9 * (2 * j - 1)
                x = pos(v)
                add(
                    f'<path d="M{pos(lo):.2f} {mid}H{pos(hi):.2f}" stroke="{color}" stroke-width="3"/>'
                )
                add(
                    f'<circle cx="{x:.2f}" cy="{mid}" r="4.5" fill="{color}"><title>{keys[j]} at σ{s}, {v:.3f}× [{lo:.3f}–{hi:.3f}]</title></circle>'
                )
                label(
                    origin + 472,
                    mid + 4,
                    f"{v:.{3 if index else 2}f}×",
                    13,
                    600,
                    "end",
                    color,
                )
    label(
        24,
        414,
        "Median paired ratios with 95% intervals. The left axis is logarithmic. The right axis is linear.",
        14,
    )
    label(
        24,
        436,
        "Main run on 300 photos with four concurrent single-threaded requests. One-worker repeat on 60 photos.",
        14,
    )
    return "\n".join(parts + ["</g>", "</svg>", ""])


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--write", action="store_true")
    p.add_argument("--data", type=Path, default=BASE)
    args = p.parse_args()
    path = args.data / "comparison.svg"
    svg = render(args.data)
    if args.write:
        path.write_text(svg)
    else:
        check(svg == path.read_text(), "Chart is out of date")
