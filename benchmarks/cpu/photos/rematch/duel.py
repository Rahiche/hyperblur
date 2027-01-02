"""Single-core rematch of the AVX2 paths and whole-frame same-grid comparison."""

import argparse
import csv
import ctypes as ct
import json
import os
import random
import time
import zipfile
from pathlib import Path
from statistics import median

from lineup import SIGMAS, compact
from run import Filters, bind, np
from study import (
    DATA,
    H,
    W,
    ZIP_SHA,
    check,
    cores,
    digest,
    inputs,
    verified_source,
    write,
)

TRIALS = 9


class Calls:
    """Use identical input and output addresses and prebound native calls."""

    def __init__(self, build):
        self.api = Filters(build / "cpu/libhyperblur.so", None, W, H)
        self.src = np.empty_like(self.api.dst)
        self.args = {}
        self.release = []
        p, i = ct.c_void_p, ct.c_int
        area = ct.CDLL(str((build / "pyramid.so").resolve()))
        create = bind(area, "area_create", p, i, i, i, i, i)
        run = bind(area, "area_run", None, p, p, p)
        free = bind(area, "area_free", None, p)
        build_mode = bind(
            self.api.hb,
            "hyperblur_plan_create_ex",
            i,
            i,
            i,
            ct.c_double,
            i,
            ct.POINTER(p),
        )
        backend = bind(self.api.hb, "hyperblur_plan_backend", ct.c_char_p, p)
        src, dst = self.src.ctypes.data, self.api.dst.ctypes.data
        for s in SIGMAS:
            for name in compact(s):
                if name.startswith("area"):
                    t, u = map(int, name[4:].split("x"))
                    plan = create(W, H, t, u, s)
                    check(plan, "Specialized plan failed")
                    self.args[s, name] = run, (plan, src, dst)
                    self.release.append((free, plan))
                else:
                    plan = p()
                    mode = int(name == "throughput")
                    check(
                        build_mode(W, H, s, mode, ct.byref(plan)) == 0,
                        "Library plan failed",
                    )
                    check(backend(plan) == b"area-avx2-fma", "Unexpected kernel")
                    self.args[s, name] = self.api.apply, (plan, src, 4 * W, dst, 4 * W)
                    self.release.append((self.api.destroy, plan))

    def time(self, s, name):
        fn, args = self.args[s, name]
        start = time.perf_counter_ns()
        code = fn(*args)
        ns = time.perf_counter_ns() - start
        check(code in (0, None) and ns > 0, "Invalid call")
        return ns

    def close(self):
        for free, plan in self.release:
            free(plan)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for key in ("build", "archive", "out"):
        p.add_argument("--" + key, type=Path, required=True)
    args = p.parse_args()
    check(digest(args.archive) == ZIP_SHA, "Archive hash")
    with (DATA / "manifest.csv").open() as f:
        photos = list(csv.DictReader(f))[30:]
    cpu = cores()[0]
    os.sched_setaffinity(0, {cpu})
    calls = Calls(args.build)
    rows, checks = [], []
    with zipfile.ZipFile(args.archive) as z:
        for j, r in enumerate(photos):
            i = int(r["index"])
            calls.src[:] = inputs(verified_source(z, r))[0]["u8"]
            # One warmup sweep, then every fifth evaluation frame on an idle VM.
            if j % 5 == 0:
                rng = random.Random(840193 + i)
                for s in rng.sample(SIGMAS, len(SIGMAS)):
                    names = compact(s)
                    trials = {n: [] for n in names}
                    for rep in range(1 + TRIALS):
                        rng.shuffle(names)
                        for n in names:
                            t = calls.time(s, n)
                            if rep:
                                trials[n].append(t)
                    for name, ts in trials.items():
                        rows.append(
                            dict(
                                i=i,
                                cpu=cpu,
                                sigma=s,
                                name=name,
                                median_ns=median(ts),
                                **{f"ns{k}": t for k, t in enumerate(ts)},
                            )
                        )
            # Check all four output lanes over every pixel on every held-out
            # photo. This is an implementation parity check, not the oracle.
            for s, t in zip(SIGMAS, (4, 8, 8, 16, 16)):
                for key in ("hb", "throughput"):
                    grid = (t, t)
                    if key == "throughput":
                        grid = {48: (16, 16), 96: (16, 32)}.get(s, grid)
                    other = "area%dx%d" % grid
                    calls.time(s, key)
                    frame = calls.api.dst.copy()
                    calls.api.dst.fill(0)
                    calls.time(s, other)
                    mismatch = int(np.count_nonzero(calls.api.dst != frame))
                    checks.append([i, s, key, other, mismatch])
            if (j + 1) % 60 == 0:
                print("Duel and parity", j + 1, "of 300", flush=True)
    calls.close()
    write(args.out / "duel.csv", rows)
    (args.out / "photos.json").write_text(
        json.dumps(checks, separators=(",", ":")) + "\n"
    )
    print(
        "Whole frames", len(checks), "differing bytes", sum(row[-1] for row in checks)
    )


if __name__ == "__main__":
    main()
