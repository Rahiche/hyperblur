"""Fresh full-size frames with an evolving width. No display or GPU work."""

import csv
import sys
import time
from hashlib import sha256
from pathlib import Path

import numpy as np
from photos import read

from speed import Lab


def sweep(t, b, m, out, gallery):
    lab = Lab(t, b, m, out)
    log = csv.writer(sys.stdout, lineterminator="\n")
    log.writerow("scene frame sigma method ms digest".split())
    # Independent sequences and validation after each run. Hashing is outside the timed call.
    for scene in ("station", "stream"):
        base = read(gallery, scene)
        x = np.empty_like(base)
        y = np.empty_like(base)

        def pan(k):
            z = (k + 5) * 2
            x[:, : 3840 - z] = base[:, z:]
            x[:, 3840 - z :] = base[:, :z]

        pairs = [("p4_r_4_16_-8", "c_4_16_-8"), ("p4_s_4_16_-8", "t_4_16_-8")]
        for mode, ref in pairs if scene == "station" else reversed(pairs):
            frames = []
            for k in range(-4, 120):
                pan(k)
                sigma = 60 - 36 * np.cos(np.pi * k / 60)
                start = time.perf_counter_ns()
                lab.apply(x, y, sigma, mode)
                elapsed = (time.perf_counter_ns() - start) / 1e6
                # Read changing rows after every frame and the full output periodically.
                digest = sha256(
                    y if k % 15 == 0 else y[(k * 13) % 2048 : ((k * 13) % 2048) + 112]
                ).hexdigest()
                frames.append((k, sigma, elapsed, digest))
            for k, sigma, elapsed, digest in frames:
                pan(k)
                lab.apply(x, y, sigma, ref)
                assert (
                    sha256(
                        y
                        if k % 15 == 0
                        else y[(k * 13) % 2048 : ((k * 13) % 2048) + 112]
                    ).hexdigest()
                    == digest
                )
                log.writerow([scene, k, sigma, mode, elapsed, digest])
            sys.stdout.flush()


if __name__ == "__main__":
    sweep(*map(Path, sys.argv[1:6]))
