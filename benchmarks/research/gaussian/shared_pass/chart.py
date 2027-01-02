"""Per-photo measurements, one paired line per design, on a common axis."""

import csv
from pathlib import Path
from statistics import median


def read(seed):
    groups = {}
    for group in ("main", "fresh", "extra"):
        with Path(f"results/end_{group}_{seed}.csv").open() as f:
            for a in csv.DictReader(f):
                if int(a["trial"]) < 0:
                    continue
                assert not int(a["diff"])
                groups.setdefault(a["scene"], {}).setdefault(a["method"], []).append(
                    float(a["total_ms"])
                )
    return {k: {m: median(v) for m, v in jobs.items()} for k, jobs in groups.items()}


a, b = read(178349), read(500251)
methods = [("p12_hb", "p12_hbDot"), ("p12_grid110", "p12_gridDot110")]


def at(k, m):
    return (a[k][m] + b[k][m]) / 2


def pos(x):
    return 158 + (x - 20) * 14.25


print(
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 920 590"><rect width="920" height="590" fill="#fbfcfa"/><g font-family="Helvetica Neue, Arial, sans-serif" fill="#122931">'
)


def label(x, y, t, size=14, weight=400, anchor="start"):
    print(
        f'<text x="{x}" y="{y}" font-size="{size}" font-weight="{weight}" text-anchor="{anchor}">{t}</text>'
    )


label(26, 38, "The correction saves time on both reduced-grid predictors", 24, 650)
label(
    26,
    64,
    "3840 × 2160   /   σ 64   /   one M3 CPU thread   /   all output bytes match on these photos",
    15,
)
for j, (x, col, name) in enumerate(
    [(29, "#087968", "HyperBlur"), (163, "#8a55b6", "Sliding DCT-V on the same grid")]
):
    print(f'<rect x="{x}" y="88" width="20" height="4" fill="{col}"/>')
    label(x + 28, 95, name)
for idx, (x, t) in enumerate([(505, "Strip repair"), (672, "Full source dot")]):
    print(
        f'<circle cx="{x}" cy="90" r="5" fill="{["#122931", "white"][idx]}" stroke="#122931" stroke-width="2"/>'
    )
    label(x + 13, 95, t)
for i in range(20, 71, 10):
    print(f'<path d="M{pos(i)},137 v392" stroke="#dae1e2"/>')
    label(pos(i), 128, str(i) + " ms", 13, 500, "middle")
for j, name in enumerate(sorted(a, key=lambda t: at(t, methods[0][0]))):
    y = 154 + 32.3 * j
    label(28, y + 5, name.replace("64", "").capitalize(), 14, 500)
    for row, ((m, d), col) in enumerate(zip(methods, ["#087968", "#8a55b6"])):
        v = pos(at(name, m))
        w = pos(at(name, d))
        cy = y + row * 11 - 5
        print(
            f'<path stroke="{col}" stroke-width="2" d="M{v},{cy}H{w}"/><circle cx="{v}" cy="{cy}" r="4.4" fill="{col}"/><circle cx="{w}" cy="{cy}" r="4.1" fill="#fff" stroke="{col}" stroke-width="2"/>'
        )
label(
    26,
    558,
    "Each endpoint averages the two launch medians for that photo. Lower is faster.",
    14,
)
label(
    26,
    578,
    "Both versions use the same profile check and thresholds. Each visit processes a fresh frame.",
    14,
)
print("</g></svg>")
