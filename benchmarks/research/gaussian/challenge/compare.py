"""Test whether adaptive queries actually equal fixed stride-eight queries, byte for byte."""

import csv
import sys
from hashlib import sha256
from pathlib import Path

import numpy as np
from quality import oracle

from ablate import EXTRA, NEW, Trial
from measure import frame, groups


def compare(d, out):
    NEW.extend(EXTRA)
    app = Trial(d)
    z = csv.writer(sys.stdout, lineterminator="\n")
    z.writerow(
        [
            "group",
            "scene",
            "adaptive",
            "fixed",
            "adaptive_sha",
            "fixed_sha",
            "diff",
            "better",
            "worse",
            "tied",
            "max_gap",
            "total_misses_adaptive",
            "total_misses_fixed",
        ]
    )
    for g in ["native", "test", "stress"]:
        with (out / ("quality_" + g + ".csv")).open() as f:
            rows = {(r["scene"], r["method"]): r for r in csv.DictReader(f)}
        for names, w, h, _ in groups(d, g):
            for name in names:
                x = frame(d, name, w, h)
                ref = None
                for m, baseline in [("rim", "fine"), ("tier3", "fine3")]:
                    y, b = np.empty_like(x), np.empty_like(x)
                    for method, target in ((m, y), (baseline, b)):
                        f, p, drop = app.job(method, 64, x, target)
                        f(*p)
                        drop(p[0])
                    dy, db = sha256(y).hexdigest(), sha256(b).hexdigest()
                    assert dy[:24] == rows[name, m]["sha"]
                    diff = (y != b)[:, :, :3]
                    total = int(diff.sum())
                    better = worse = peak = 0
                    if total:
                        if ref is None:
                            src = x[:, :, :3] if np.all(x[:, :, 3] == 255) else x
                            ref = oracle(src, 64)[:, :, :3]
                        v = y[:, :, :3][diff].astype(float)
                        u = b[:, :, :3][diff].astype(float)
                        a = np.abs(v - ref[diff]) > 0.500000001
                        c = np.abs(u - ref[diff]) > 0.500000001
                        better = int((~a & c).sum())
                        worse = int((a & ~c).sum())
                        peak = np.max(abs(u - v))
                    misses = int(rows[name, m]["miss"])
                    z.writerow(
                        [
                            g,
                            name,
                            m,
                            baseline,
                            dy,
                            db,
                            total,
                            better,
                            worse,
                            total - better - worse,
                            peak,
                            misses,
                            misses + better - worse,
                        ]
                    )


if __name__ == "__main__":
    compare(Path(sys.argv[1]), Path(sys.argv[2]))
