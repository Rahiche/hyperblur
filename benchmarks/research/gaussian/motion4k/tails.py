"""Recheck slow frames with random ordering and a process-time diagnostic."""

import csv
import random
import resource
import sys
import time
from hashlib import sha256
from pathlib import Path

import numpy as np
from photos import read

from speed import Lab


def probe(t, b, m, out, gallery):
    lab = Lab(t, b, m, out)
    log = csv.writer(sys.stdout, lineterminator="\n")
    log.writerow(
        "scene frame trial sigma method wall_ms cpu_ms minflt majflt switches digest".split()
    )
    rng = random.Random(17303)
    cases = [("stream", 91), ("station", 16), ("station", 17), ("stream", 48)]
    images = {z: read(gallery, z) for z in ["station", "stream"]}
    y = np.empty_like(images["stream"])
    for rep in range(-2, 40):
        rng.shuffle(cases)
        for scene, k in cases:
            x = np.roll(images[scene], -(k + 5) * 2, axis=1)
            sigma = 60 - 36 * np.cos(np.pi * k / 60)
            modes = ["p4_r_4_16_-8", "p4_s_4_16_-8", "p4_a_8_8"]
            rng.shuffle(modes)
            for mode in modes:
                before = resource.getrusage(resource.RUSAGE_SELF)
                cpu = time.process_time_ns()
                wall = time.perf_counter_ns()
                lab.apply(x, y, sigma, mode)
                elapsed = (time.perf_counter_ns() - wall) / 1e6
                used = (time.process_time_ns() - cpu) / 1e6
                after = resource.getrusage(resource.RUSAGE_SELF)
                stats = [
                    getattr(after, m) - getattr(before, m)
                    for m in ["ru_minflt", "ru_majflt", "ru_nivcsw"]
                ]
                digest = sha256(
                    y[(k * 13) % 2048 : ((k * 13) % 2048) + 112]
                ).hexdigest()
                log.writerow(
                    [scene, k, rep, sigma, mode, elapsed, used, *stats, digest]
                )
        sys.stdout.flush()


if __name__ == "__main__":
    probe(*map(Path, sys.argv[1:6]))
