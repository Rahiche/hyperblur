"""How much of the gain in nearest-byte accuracy depends on the target radius?"""

import csv
import sys
from hashlib import sha256

import numpy as np

from bench import Runner, items, load
from quality import direct, metrics, oracle


def run(r):
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(
        [
            "scene",
            "width",
            "height",
            "sigma",
            "method",
            "digest",
            "cut",
            "psnr",
            "rmse",
            "edge",
            "peak",
            "miss",
            "boundary_miss",
            "p99",
            "oracle_gap",
        ]
    )
    for name, _, _, sigmas in items("kodak"):
        x = load(r.home, name)
        h, w = x.shape[:2]
        for s in sigmas:
            outputs = {}
            for m in ("precise", "guard", "guard3", "default"):
                y = np.empty_like(x)
                f, p, drop = r.bind(m, s, x, y)
                if f(*p):
                    raise RuntimeError
                drop(p[0])
                outputs[m] = (sha256(y).hexdigest()[:24], y)
            for cut in (3, 4, 5, 8):
                ref = oracle(x[:, :, :3], s, cut)
                ix = [0, w // 2, w - 1]
                iy = [0, h // 2, h - 1]
                gap = np.max(
                    np.abs(ref[np.ix_(iy, ix)] - direct(x[:, :, :3], s, iy, ix, cut))
                )
                assert gap < 1e-9
                for m, (digest, y) in outputs.items():
                    writer.writerow(
                        [name, w, h, s, m, digest, cut, *metrics(y[:, :, :3], ref), gap]
                    )
        sys.stdout.flush()


if __name__ == "__main__":
    run(Runner(sys.argv[1]))
