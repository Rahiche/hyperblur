"""Re-use saved Flutter moments, scoring masked outputs on a common interior."""

import csv
import json
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from bounds import HERE, spectra
from challenge import refined
from evaluate import masks, pack
from model import blur, decode, encode, hadamard, local

from mixed import MAIN, THIRD, decode4, encode4


def outputs(m, q):
    rs = next(masks((68, 120)))[1][:, :66]
    rows = [(s, row) for fam, s, row in spectra() if fam == "fit5p4"]
    raw = np.stack([local(m, q, r) for r in rs])
    ref = {s: blur(raw, row) for s, row in rows}

    def ordinary(name, u, v):
        d = np.stack([local(u, v, r) for r in rs]) - raw
        for s, row in rows:
            yield name, s, blur(d, row)

    w = hadamard(q)
    w[3] = 0
    yield from ordinary("cell4", m, hadamard(w) / 4)
    # Sharp identical cell-local minimax decoder. Store M and q[1:].
    k = 64 / 45 - 1
    recovered = k * (q[1] + q[2]) - k * k * q[3]
    yield from ordinary("cornerDrop", m, np.array([recovered, *q[1:]]))
    for mode in ("shared", "quarter", "quincunx"):
        yield from ordinary(mode, *decode(encode(m, q, mode), mode))
    rules = json.loads((HERE / "refined.json").read_text())
    yield from ordinary("walshJoint32", *refined("walsh", rules["walsh"], m, q))
    for name, rule in [("main", MAIN), ("third", THIRD)]:
        z = encode4(m, q, rule)
        if name == "main":
            yield from ordinary("noCorrection", *decode(z, "shared"))
        a, b, den, _ = rule
        z8 = pack(z, [1, 1, 1, 1 + 4 * (a + b) ** 2 / den], [8] * 4)
        for s, row in rows:
            for mark, z0 in [(name, z), (name + "32", z8)]:
                got = np.stack([decode4(z0, r, row, rule) for r in rs])
                yield mark, s, got - ref[s]


def main():
    w = csv.writer(sys.stdout, lineterminator="\n")
    w.writerow(
        ["pair", "channel", "method", "sigma", "rms", "peak", "delta_rms", "delta_peak"]
    )
    records = {}
    for pair, arr in np.load(HERE / "flutter.npz").items():
        for ch, z in zip("RGB", arr / (2**23)):
            for name, s, d in outputs(z[0], z[1:]):
                a = d[:, 17:-17, 17:-17]
                assert a.shape == (32, 32, 86)
                b = np.diff(a, axis=0)
                v = [np.mean(a * a), np.max(abs(a)), np.mean(b * b), np.max(abs(b))]
                records.setdefault(name, []).append(v)
                w.writerow(
                    [pair, ch, name, s, np.sqrt(v[0]), v[1], np.sqrt(v[2]), v[3]]
                )
    for name, rec in records.items():
        a = np.array(rec)
        assert len(a) == 30
        print(
            name,
            *[
                np.sqrt(a[:, i].mean()) if i % 2 == 0 else a[:, i].max()
                for i in range(4)
            ],
            file=sys.stderr,
        )


if __name__ == "__main__":
    main()
