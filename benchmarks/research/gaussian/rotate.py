"""Native input rotation with either a reused plan or planning and destruction charged."""

import csv
import random
import sys
from hashlib import sha256
from time import perf_counter_ns as now

import numpy as np

from bench import Runner, load


def test(r, seed):
    rng = random.Random(seed)
    cases = [
        (w, h, s)
        for w, h in ((1344, 864), (1920, 1080), (3840, 2160))
        for s in (16, 64, 96)
    ]
    rng.shuffle(cases)
    z = csv.writer(sys.stdout, lineterminator="\n")
    z.writerow(
        [
            "seed",
            "width",
            "height",
            "sigma",
            "scene",
            "trial",
            "method",
            "boundary",
            "ms",
            "digest",
        ]
    )
    for w, h, s in cases:
        names = ["kodim04", "kodim08", "kodim16", "kodim22"]
        images = [load(r.home, n, w, h) for n in names]
        y = np.empty_like(images[0])
        methods = [
            "precise",
            "stream",
            "thin",
            "bare",
            "dual",
            "guard",
            "guard3",
            "default",
            "fast",
        ]
        rng.shuffle(methods)
        expected = {}
        jobs = [(m, t) for m in methods for t in ("reuse", "once")]
        prepared = {m: r.bind(m, s, images[0], y) for m in methods}
        order = list(range(len(images)))
        # Time the same image once per case in each method. The rotation happens
        # every call, including between modes. Each sweep balances method x photo.
        for repeat in range(-1, 3):
            rng.shuffle(jobs)
            for m, t in jobs:
                for ix in order:
                    x = images[ix]
                    if t == "reuse":
                        f, args, drop = prepared[m]
                        src = (args[0], x.ctypes.data, *args[2:])
                        tick = now()
                        code = f(*src)
                        elapsed = now() - tick
                    else:
                        tick = now()
                        f, args, drop = r.bind(m, s, x, y)
                        code = f(*args)
                        drop(args[0])
                        elapsed = now() - tick
                    if code:
                        raise RuntimeError(code)
                    _ = int(y[w % h, h % w, 1])
                    if repeat in (-1, 2):
                        digest = sha256(y).hexdigest()[:24]
                        if repeat == -1:
                            expected.setdefault((m, ix), digest)
                        assert expected[m, ix] == digest
                    if repeat >= 0:
                        z.writerow(
                            [
                                seed,
                                w,
                                h,
                                s,
                                names[ix],
                                repeat,
                                m,
                                t,
                                elapsed * 1e-6,
                                expected[m, ix],
                            ]
                        )
        for f, args, drop in prepared.values():
            drop(args[0])
        for j in order:
            assert expected["precise", j] == expected["stream", j]
        sys.stdout.flush()


if __name__ == "__main__":
    test(Runner(sys.argv[1]), int(sys.argv[2]))
