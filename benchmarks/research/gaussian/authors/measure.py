"""Fresh one-shot API timings and output recording. See also sliding.cpp."""

import csv
import ctypes as ct
import random
import sys
import time
from hashlib import sha256
from pathlib import Path

import bench
import numpy as np

from fixtures import prior
from run_guard import Run, bind, photo


class Bench(Run):
    def __init__(self, t, b):
        super().__init__(t, b)
        lib = ct.CDLL(str(t / "op.dylib"))
        assert lib.prepare_cv()
        self.upstream = bind(
            lib, "upstream", ct.c_int, ct.c_void_p, ct.c_void_p, *[ct.c_int] * 4
        )

    def render(self, x, y, s, m, st):
        if m.startswith("op"):
            assert (
                self.upstream(
                    x.ctypes.data, y.ctypes.data, x.shape[1], x.shape[0], s, int(m[2:])
                )
                == 0
            )
        else:
            self.apply(x, y, s, m, st)


def cases(t, group):
    if group == "hard":
        for s, k, (x, i, j, ref) in prior(t):
            yield f"w{s}-{k}", x, s
    elif group == "stress":
        for name in ("half", "checker", "noise", "border"):
            yield name, bench.load(t, name, 1920, 1080), 64
    elif group == "small":
        for n in ("library", "duck"):
            yield n, photo(t, n)[952:1208, 1792:2048].copy(), 32
    elif group == "external":
        for n in ["library", "duck"]:
            x = photo(t, n)
            yield n + "HD", x[540:1620, 960:2880].copy(), 64
    else:
        names = (t / "names").read_text().split()
        if group in ("exact", "probe"):
            names = ["duck"]
        for name in names:
            yield name, photo(t, name), 64


def run(t, b, group, seed, methods, n):
    app = Bench(t, b)
    out = csv.writer(sys.stdout, lineterminator="\n")
    out.writerow(
        [
            "case",
            "mode",
            "sigma",
            "trial",
            "ms",
            "cpu_ms",
            "third",
            "second",
            "full",
            "first",
            "enhanced",
            "sha",
        ]
    )
    rng = random.Random(seed)
    # Freeze inputs before timing any renders.
    entries = list(cases(t, group))
    hashes = {}
    jobs = [(name, x, s, m) for name, x, s in entries for m in methods]
    buffers = {x.shape: np.empty_like(x) for name, x, s in entries}
    st = np.zeros(5, np.int32)
    for trial in range(-min(n, 2), n):
        rng.shuffle(jobs)
        for name, x, s, mode in jobs:
            st.fill(0)
            y = buffers[x.shape]
            cpu = time.process_time_ns()
            start = time.perf_counter_ns()
            app.render(x, y, s, mode, st)
            ms = (time.perf_counter_ns() - start) * 1e-6
            cpu = (time.process_time_ns() - cpu) * 1e-6
            _ = int(y[trial, 0, 1])
            if trial < 0 or trial == n - 1:
                digest = sha256(y).hexdigest()
                assert hashes.setdefault((name, mode), digest) == digest
                if trial == n - 1:
                    y.tofile(t / (group + "-" + mode + "-" + name + ".out"))
            if trial >= 0:
                out.writerow([name, mode, s, trial, ms, cpu, *st, hashes[name, mode]])
            sys.stdout.flush()


if __name__ == "__main__":
    t, b, group, seed, n, *m = sys.argv[1:]
    run(Path(t), Path(b), group, int(seed), m, int(n))
