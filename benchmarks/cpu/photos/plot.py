"""Draw the paired CPU comparisons using only the standard library."""

import argparse
from pathlib import Path

from architectures import BASE, HOSTS
from report import SIGMAS, rows
from verify import check

FILE = Path(__file__).with_name("comparison.svg")
COLORS = ("#2563b0", "#ba471f", "#008172")


def render(dispatch=False):
    reference = "Fitted" if dispatch else "OpenCV"
    current = "new default" if dispatch else "HyperBlur"
    title = (
        "HyperBlur default vs fitted"
        if dispatch
        else "HyperBlur vs the frozen high-quality OpenCV path"
    )
    hosts = (
        {
            "Intel": BASE / "cpu-dispatch/intel",
            "AMD": BASE / "cpu-dispatch/amd",
            "Arm": BASE / "cpu-dispatch/arm",
        }
        if dispatch
        else HOSTS
    )
    setting = "fitted" if dispatch else "frozen"
    parts = [
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 960 386" role="img" aria-labelledby="title desc">',
        f'<title id="title">{title}</title>',
        f'<desc id="desc">Paired {reference} time divided by {current} time for 300 photographs on each CPU. Ratios over one favor {current}. Each panel has its own scale.</desc>',
        '<rect width="960" height="386" rx="12" fill="#f8fafc"/>',
        '<g font-family="system-ui, sans-serif" fill="#182b42">',
    ]
    add = parts.append

    def label(x, y, text, size=14, weight=400, anchor="start"):
        add(
            f'<text x="{x}" y="{y:.1f}" font-size="{size}" font-weight="{weight}" text-anchor="{anchor}">{text}</text>'
        )

    label(24, 32, f"{reference} time ÷ {current} time", 20, 700)
    label(24, 55, f"Above 1× favors {current}", 14)
    points = {}
    labels = ("Intel Xeon", "AMD EPYC", "Arm Altra")
    for j, (host, path) in enumerate(hosts.items()):
        x = 545 + 135 * j
        add(f'<rect x="{x}" y="25" width="12" height="12" rx="2" fill="{COLORS[j]}"/>')
        label(x + 18, 36, labels[j], 14, 600)
        for r in rows(path / "pairs"):
            if dispatch and r["plan"] != "default":
                continue
            if r["stage"] == "test" and r["setting"] == setting:
                check(r["both"] == "1", "Do not chart an unmatched method")
                points[r["mode"], int(r["sigma"]), j] = [
                    float(r[k]) for k in ("speed", "ci_low", "ci_high")
                ]
    for index, (mode, title, lo, hi, ticks) in enumerate(
        [
            ("u8", "Decoded BGRA8", 0, 5, (0, 1, 2, 3, 4, 5)),
            ("jpeg", "Full JPEG pipeline", 0.75, 1.5, (0.75, 1, 1.25, 1.5)),
        ]
    ):
        x0 = 62 + 478 * index
        label(x0, 92, title, 17, 650)

        def y(v, lo=lo, hi=hi):
            return 303 - 191 * (v - lo) / (hi - lo)

        for tick in ticks:
            yy = y(tick)
            line = "#455b72" if tick == 1 else "#dbe3ec"
            label(x0 - 8, yy + 4, f"{tick:g}×", 12, 600 if tick == 1 else 400, "end")
            add(f'<path d="M{x0} {yy:.2f}h396" stroke="{line}"/>')
        for i, s in enumerate(SIGMAS):
            x = x0 + 38 + 80 * i
            label(x, 326, f"σ{s}", 14, 500, "middle")
            for j, color in enumerate(COLORS):
                r, a, b = points[mode, s, j]
                check(lo < a <= r <= b < hi, "Chart range")
                cx = x + 17 * (j - 1)
                add(
                    f'<rect x="{cx - 7}" y="{min(y(1), y(r)):.2f}" width="14" height="{abs(y(1) - y(r)):.2f}" fill="{color}"><title>{labels[j]}, σ{s}, {r:.3f}× ({a:.3f}–{b:.3f})</title></rect>'
                )
                add(
                    f'<path d="M{cx} {y(a):.2f}V{y(b):.2f}" stroke="#182b42" stroke-width="2"/>'
                )
    label(
        24,
        365,
        "Median paired ratios on 300 held-out photos. Thin lines show 95% photo-bootstrap intervals. Panel scales differ.",
        14,
    )
    return "\n".join(parts + ["</g>", "</svg>", ""])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true")
    parser.add_argument(
        "--dispatch", action="store_true", help="Draw default vs fitted"
    )
    args = parser.parse_args()
    dest = BASE / "cpu-dispatch/comparison.svg" if args.dispatch else FILE
    if args.write:
        dest.write_text(render(args.dispatch))
    else:
        check(dest.read_text() == render(args.dispatch), "Stale comparison.svg")
