"""Ex post lower bounds for a global distance-to-half gate, without charging detection."""

import csv
import sys
from hashlib import sha256
from pathlib import Path

import numpy as np


def audit(t, r):
    out = csv.writer(sys.stdout, lineterminator="\n")
    out.writerow(
        [
            "scene",
            "mode",
            "previous_sha",
            "verified_raw_sha",
            "wrong",
            "outside_max",
            "margin_min",
            "flags_min",
            "cap",
            "work_factor",
        ]
    )
    with open("../authors/results/quality.csv") as f:
        m = {
            (z["case"], z["mode"]): z for z in csv.DictReader(f) if z["group"] == "main"
        }
    for name in (t / "names").read_text().split():
        h, w = 2160, 3840
        gold = np.fromfile(t / ("main-fft-" + name + ".out"), np.uint8).reshape(h, w, 4)
        for label, base in [("sc9", "loop9"), ("ass", "ass384")]:
            row = m[name, base]
            assert sha256(gold).hexdigest() == row["reference"]
            x = np.fromfile(
                r / (label + "-" + name + ".bin"),
                np.float32 if label == "sc9" else np.int16,
            ).reshape(3, h, w)
            # Preserve published FP32 scaling. int16 -> float conversion is exact.
            pred = x.astype(np.float32) * (255.0 if label == "sc9" else 255.0 / 16384.0)
            pack = np.full_like(gold, 255)
            pack[:, :, :3] = (
                np.clip(pred + 0.5, 0, 255).astype(np.uint8).transpose(1, 2, 0)
            )
            sha = sha256(pack).hexdigest()
            if base == "loop9":
                assert sha == row["actual"]
            # A pre-rounding error cannot be changed unless its distance is inside the gate.
            wrong = (pack[:, :, :3] != gold[:, :, :3]).transpose(2, 0, 1)
            dist = np.abs(pred - np.floor(pred) - 0.5)
            assert np.isfinite(dist).all()
            required = float(np.max(dist[wrong], initial=0))
            need = int(np.count_nonzero(dist <= required))
            cap = h * w // 192 + 160
            out.writerow(
                [
                    name,
                    label,
                    row["actual"],
                    sha,
                    int(wrong.sum()),
                    int(np.count_nonzero(wrong & (dist > 17.0 / 65536.0 + 1.0e-5))),
                    required,
                    need,
                    cap,
                    need / cap,
                ]
            )
            sys.stdout.flush()


if __name__ == "__main__":
    audit(*map(Path, sys.argv[1:]))
