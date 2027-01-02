"""Audit all full outputs, including every pixel on the ten witnesses."""

import csv
import sys
from collections import defaultdict
from hashlib import sha256
from pathlib import Path

import numpy as np
from quality import direct, oracle

from measure import cases

SLIDES = ["loop3", "loop9", "loop9b", "tile9", "tileAuto"]


def rows(path):
    return list(csv.DictReader(path.open()))


def audit(t, results, group):
    entries = defaultdict(dict)
    paths = {
        "main": [
            "main_*",
            "cvall",
            "final_*",
            "repeat_*",
            "sweep",
            "normalized_*",
            "edge_*",
            "last_*",
        ],
        "hard": ["hard_*", "repair_*", "fixed_*", "witness_*", "allten_*"],
        "external": ["external", "cvgauss", "hd", "hd2", "hd3"],
        "stress": ["stress_*", "tails_*", "dense_*", "caps_*", "fallback_*"],
        "small": ["small", "crop", "crop2", "crop3"],
    }[group]
    for pattern in paths:
        for p in sorted(results.glob(pattern + ".csv")):
            for r in rows(p):
                d = entries[r["case"]]
                assert d.setdefault(r["mode"], r["sha"]) == r["sha"]
    labels = (
        SLIDES if group == "main" else ["stock", "stockpad"] if group == "small" else []
    )
    for m in labels:
        for r in rows(results / (m + ".csv")):
            d = entries[r["scene"]]
            assert d.setdefault(m, r["checksum"]) == r["checksum"]
    frozen = {
        r["scene"]: r["nearest_sha"]
        for r in rows(Path("../published/results/quality_main.csv"))
    }
    witness = {r["sha"]: r for r in rows(Path("../published/results/witness.csv"))}
    for name, x, s in cases(t, group):
        h, w = x.shape[:2]
        src = sha256(x).hexdigest()
        planes = 3 if np.all(x[:, :, 3] == 255) else 4
        ref = oracle(x[:, :, :planes], s)
        js = np.linspace(0, h - 1, 17, dtype=int)
        ix = np.linspace(0, w - 1, 19, dtype=int)
        probes = abs(direct(x[:, :, :planes], s, js, ix) - ref[np.ix_(js, ix)]).max()
        assert probes < 1e-9
        gold = np.full_like(x, 255)
        gold[:, :, :planes] = np.floor(ref + 0.5)
        nearest = sha256(gold).hexdigest()
        if group == "main":
            assert frozen[name] == nearest
        point = None
        if group == "hard":
            r = witness[src]
            point = (int(r["row"]), int(r["col"]), 0)
            assert abs(ref[point] - float(r["target"])) < 1e-9
        cache = {}
        assert entries[name]
        for m, exp in sorted(entries[name].items()):
            key = m if m in labels else group + "-" + m
            y = np.fromfile(t / (key + "-" + name + ".out"), np.uint8).reshape(x.shape)
            digest = sha256(y).hexdigest()
            if planes == 3:
                assert np.all(y[:, :, 3] == 255)
            if m in labels:
                u = 0
                for j in y.ravel()[::103].tolist():
                    u = (u * 31 + j) & ((1 << 64) - 1)
                assert str(u) == exp
            else:
                assert exp == digest
            if digest not in cache:
                dif = int(np.count_nonzero(y[:, :, :3] != gold[:, :, :3]))
                a = np.abs(y[:, :, :3] - ref[:, :, :3])
                peak = a.max()
                miss = a > 0.500000001
                per = int(miss[[0, -1]].sum() + miss[:, [0, -1]].sum())
                n = int(miss.sum())
                np.square(a, out=a)
                psnr = 10 * np.log10(255**2 / a.mean())
                del a, miss
                cache[digest] = [dif, n, peak, psnr, per]
            yield [
                group,
                name,
                m,
                s,
                w,
                h,
                src,
                nearest,
                digest,
                probes,
                *cache[digest],
                "" if point is None else int(y[point] != gold[point]),
                int(
                    np.count_nonzero(
                        y[384:-384, 384:-384, :3] != gold[384:-384, 384:-384, :3]
                    )
                )
                if group == "main"
                else "",
            ]


if __name__ == "__main__":
    t, r = map(Path, sys.argv[1:3])
    out = csv.writer(sys.stdout, lineterminator="\n")
    out.writerow(
        [
            "group",
            "case",
            "mode",
            "sigma",
            "width",
            "height",
            "input",
            "reference",
            "actual",
            "probes",
            "diff",
            "misses",
            "peak",
            "psnr",
            "perimeter",
            "center_miss",
            "interior_diff",
        ]
    )
    for group in sys.argv[3:]:
        for row in audit(t, r, group):
            out.writerow(row)
            sys.stdout.flush()
