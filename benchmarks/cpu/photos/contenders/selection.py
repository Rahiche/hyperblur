"""Candidate menu and a priori selection rules. No evaluation data here."""

from collections import defaultdict
from statistics import mean, median

from verify import compare

SIGMAS = (16, 32, 48, 64, 96)


def menu(s):
    q = (4, 8, 16, 16, 16)[SIGMAS.index(s)]
    fixed = [
        "hb",
        f"q{q}",
        "imagej",
        "imagej-tight",
        "vyv",
        "fast",
        "next",
        "stack",
        "boxes",
        "ff1",
        "ff6",
    ]
    # Conventional bilinear reconstruction at the same or a finer grid.
    physical = [
        (t, u)
        for t in (2, 4, 8, 16, 32)
        for u in (4, 8, 16, 32)
        if 2 <= s / t <= 8 and 2 <= s / u <= 8 and 0.5 <= u / t <= 2
    ]
    return fixed + [f"area{t}x{u}" for t, u in physical]


def width_checks(edges):
    gaps = defaultdict(list)
    for r in edges:
        key = int(r["sigma"]), r["name"]
        gaps[key].extend(abs(float(r[k]) / key[0] - 1) for k in ("x", "y"))
    return {
        k: len(v) == 16 and max(v) <= 0.05 and mean(v) <= 0.03 for k, v in gaps.items()
    }


def group(records):
    result = defaultdict(list)
    for r in records:
        result[int(r["sigma"]), r["name"]].append(r)
    return result


def select(records, edges):
    groups = group(records)
    widths = width_checks(edges)
    selected = {}
    for s in SIGMAS:
        names = menu(s)
        # Keep every external method, including fast configurations that miss.
        keep = [n for n in names if not n.startswith("area")]
        controls = [n for n in names if n.startswith("area")]
        controls.sort(key=lambda n: median(float(r["ms"]) for r in groups[s, n]))
        matched = [
            n
            for n in controls
            if compare(groups[s, "hb"], groups[s, n], widths[s, "hb"] and widths[s, n])[
                0
            ]
        ]
        # Retain the fastest overall and two fastest matched. Always include
        # an independent same-spacing result at the frozen OpenCV scale.
        t = int(keep[1][1:])
        selected[str(s)] = list(
            dict.fromkeys(keep + [controls[0]] + matched[:2] + [f"area{t}x{t}"])
        )
    return selected
