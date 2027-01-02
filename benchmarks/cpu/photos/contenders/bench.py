"""Single-thread decoded-pixel contenders, with all scoring outside timing."""

import argparse
import csv
import ctypes as ct
import json
import multiprocessing as mp
import os
import platform
import random
import sys
import time
import zipfile
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from statistics import median

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from run import Filters, bind, coordinates, cv, encode, np, quality, reference
from selection import SIGMAS, menu, select
from study import (
    DATA,
    ZIP_SHA,
    H,
    W,
    check,
    cores,
    digest,
    inputs,
    verified_source,
    write,
)

TICK = time.perf_counter_ns
RUST = ("fast", "next", "stack", "boxes")


class Bench(Filters):
    def __init__(self, build, choices):
        import jpype as jp

        super().__init__(build / "cpu/libhyperblur.so", None, W, H)
        jp.startJVM(
            "-Djava.awt.headless=true",
            "-XX:ActiveProcessorCount=1",
            "-Xms256m",
            "-Xmx1024m",
            "-XX:+UseSerialGC",
            "-Xbatch",
            classpath=[str(build), str(build / "ij.jar")],
        )
        self.java = jp.JClass("PhotoBlur")(W, H)
        self.ints = jp.JArray(jp.JInt)
        self.choices = choices
        rec = ct.CDLL(str((build / "recursive.so").resolve()))
        area = ct.CDLL(str((build / "pyramid.so").resolve()))
        rust = ct.CDLL(str((build / "rust.so").resolve()))
        p, i, f, d = ct.c_void_p, ct.c_int, ct.c_float, ct.c_double
        self.vyv = bind(rec, "vyv", d, p, i, i, f)
        self.rust = bind(rust, "rust_blur", i, p, p, i, i, i, i)
        self.ff_apply = bind(rec, "ff_apply", d, p, p, p)
        self.ff_free = bind(rec, "ff_free", None, p)
        check(rec.ff_avx2() == 1, "FFmpeg must detect AVX2")
        create = bind(rec, "ff_create", p, i, i, f, i)
        area_create = bind(area, "area_create", p, i, i, i, i, i)
        self.area_run = bind(area, "area_run", None, p, p, p)
        self.area_free = bind(area, "area_free", None, p)
        self.ff = {}
        self.area = {}
        self.planar = np.empty((3, H, W), np.uint8)
        self.planes = np.empty((3, H, W), np.float32)
        for key, names in choices.items():
            s = int(key)
            self.prepare(s)
            for name in names:
                if name.startswith("area"):
                    t, u = map(int, name[4:].split("x"))
                    self.area[s, name] = area_create(W, H, t, u, s)
                    check(self.area[s, name], "Area setup")
                if name.startswith("ff"):
                    steps = int(name[2:])
                    self.ff[s, name] = create(
                        W, H, s * (1.126 if steps == 1 else 1.03), steps
                    )
                    check(self.ff[s, name], "FFmpeg setup")
        check(cv.getNumThreads() == 1 and not cv.ocl.useOpenCL(), "OpenCV setup")

    def source(self, bgra):
        check(
            bgra.flags.c_contiguous
            and bgra.shape == (H, W, 4)
            and bgra.dtype == np.uint8,
            "Input",
        )
        self.src = bgra
        self.packed = self.ints(bgra.view(np.int32).reshape(-1))
        self.gbr = bgra.transpose(2, 0, 1)[[1, 0, 2]].copy()

    def apply_one(self, s, name, extract=True):
        src, dst = self.src, self.dst
        if name.startswith("imagej"):
            elapsed = (
                self.java.run(self.packed, s, 0.002 if name == "imagej" else 0.0002)
                / 1e6
            )
            if extract:
                dst = (
                    np.asarray(self.java.result(), dtype=np.int32)
                    .view(np.uint8)
                    .reshape(H, W, 4)
                )
        elif name == "vyv":
            np.copyto(self.planes, self.gbr, casting="safe")
            elapsed = self.vyv(self.planes.ctypes.data, W, H, s)
            if extract:
                check(np.isfinite(self.planes).all(), "VYV nonfinite")
                dst = (
                    self.planes[[1, 0, 2]]
                    .transpose(1, 2, 0)
                    .round()
                    .clip(0, 255)
                    .astype(np.uint8)
                )
        elif name.startswith("ff"):
            elapsed = self.ff_apply(
                self.ff[s, name], self.gbr.ctypes.data, self.planar.ctypes.data
            )
            if extract:
                dst = self.planar[[1, 0, 2]].transpose(1, 2, 0)
        elif name in RUST:
            if name != "boxes":
                np.copyto(dst, src)
            radius = (round(2.318 * s), 2 * s - 1, round(2.318 * s) - 1, s)[
                RUST.index(name)
            ]
            start = TICK()
            code = self.rust(
                src.ctypes.data, dst.ctypes.data, W, H, RUST.index(name), radius
            )
            elapsed = (TICK() - start) / 1e6
            check(code == 0, "libblur failed")
        elif name.startswith("area"):
            start = TICK()
            self.area_run(self.area[s, name], src.ctypes.data, dst.ctypes.data)
            elapsed = (TICK() - start) / 1e6
        else:
            method = "hyperblur" if name == "hb" else name
            start = TICK()
            dst = self.run(src, s, method, "u8")
            elapsed = (TICK() - start) / 1e6
        check(
            elapsed > 0 and dst.shape[:2] == (H, W) and dst.dtype == np.uint8,
            "Bad filter result",
        )
        return elapsed, dst

    def close(self):
        for graph in self.ff.values():
            self.ff_free(graph)
        for plan in self.area.values():
            self.area_free(plan)
        super().close()


def probes(cpu, build, choices):
    os.sched_setaffinity(0, {cpu})
    bench = Bench(build, choices)
    rows = []
    for shift in (0, 3, 8, 13, 16, 21, 25, 30):
        step = np.zeros((H, W, 3), np.uint8)
        step[:, W // 2 + shift :, 0] = 255
        step[H // 2 + shift :, :, 1] = 255
        step[:, :, 2] = step[:, :, 0]
        bench.source(inputs(encode(step, 95))[0]["u8"])
        for s in SIGMAS:
            for name in choices[str(s)]:
                _, out = bench.apply_one(s, name)

                def width(line):
                    y = np.maximum.accumulate(line.astype(np.float64) / 255)
                    lo, hi = np.interp([0.1, 0.9], y, np.arange(len(y)))
                    return round((hi - lo) / 2.5631031310892, 5)

                rows.append(
                    {
                        "sigma": s,
                        "name": name,
                        "shift": shift,
                        "x": width(out[H // 4, :, 0]),
                        "y": width(out[:, W // 4, 1]),
                    }
                )
    bench.close()
    return rows


def work(cpu, build, choices, archive, records, stage):
    os.sched_setaffinity(0, {cpu})
    bench = Bench(build, choices)
    reps = 2 if stage == "cal" else 3
    rows = []
    with zipfile.ZipFile(archive) as z:
        for j, r in enumerate([records[0], *records]):
            i = int(r["index"])
            src, bgr = inputs(verified_source(z, r))
            bench.source(src["u8"])
            if j == 0:
                for k in range(16):
                    bench.apply_one(
                        16 if k % 2 else 64,
                        "imagej" if k % 3 else "imagej-tight",
                        False,
                    )
            xs, ys = coordinates(W, i), coordinates(H, i // 7)
            rng = random.Random(721223 + i)
            sigmas = list(map(int, choices))
            rng.shuffle(sigmas)
            for s in sigmas:
                if j:
                    ref = reference(bgr, xs, ys, s)
                names = choices[str(s)].copy()
                trials = {n: [] for n in names}
                for rep in range(reps if j else 1):
                    rng.shuffle(names)
                    for n in names:
                        last = bool(j and rep == reps - 1)
                        elapsed, dst = bench.apply_one(s, n, last)
                        trials[n].append(elapsed)
                        if last:
                            err = quality(dst, ref, xs, ys)
                            row = {"i": i, "cpu": cpu, "sigma": s, "name": n}
                            row.update(
                                {
                                    k: round(float(v), 5)
                                    for k, v in zip(
                                        ("psnr", "p99", "max", "edge_rmse"), err
                                    )
                                }
                            )
                            row["ms"] = round(median(trials[n]), 5)
                            row.update(
                                {f"t{k}": round(t, 5) for k, t in enumerate(trials[n])}
                            )
                            rows.append(row)
            if j and (j % 10 == 0 or j == len(records)):
                print(stage, "CPU", cpu, f"{j}/{len(records)} verified", flush=True)
    bench.close()
    return rows


def stage(args, records, cpus, choices, label):
    start = TICK()
    with ProcessPoolExecutor(
        max_workers=len(cpus), mp_context=mp.get_context("spawn")
    ) as pool:
        futures = [
            pool.submit(
                work,
                c,
                args.build,
                choices,
                args.archive,
                records[j :: len(cpus)],
                label,
            )
            for j, c in enumerate(cpus)
        ]
        rows = [row for f in futures for row in f.result()]
    rows.sort(key=lambda r: (r["i"], r["sigma"], r["name"]))
    write(args.out / (label + ".csv"), rows)
    print(label, len(rows), round((TICK() - start) / 1e9, 1), "seconds", flush=True)
    for key, names in choices.items():
        for n in names:
            batch = [r for r in rows if r["sigma"] == int(key) and r["name"] == n]
            print(
                label,
                key,
                n,
                *(round(median(r[k] for r in batch), 3) for k in ("ms", "psnr")),
                flush=True,
            )
    return rows


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for n in ("build", "archive", "out"):
        p.add_argument("--" + n, type=Path, required=True)
    args = p.parse_args()
    args.out.mkdir(parents=True, exist_ok=False)
    check(digest(args.archive) == ZIP_SHA, "Wrong archive")
    with (DATA / "manifest.csv").open() as f:
        records = list(csv.DictReader(f))
    check(
        [int(r["DIV2K"]) for r in records]
        == random.Random(431706).sample(range(1, 801), 330),
        "Split",
    )
    cpus = cores()
    check(len(cpus) == 4 and sys.byteorder == "little", "CPU requirements")
    choices = {str(s): menu(s) for s in SIGMAS}
    meta = {
        "cpus": cpus,
        "arch": platform.machine(),
        "system": platform.system(),
        "python": platform.python_version(),
        "opencv": cv.__version__,
        "ipp": cv.ipp.useIPP(),
        "opencl": cv.ocl.useOpenCL(),
        "threads": cv.getNumThreads(),
        "numpy": np.__version__,
        "archive_sha256": ZIP_SHA,
        "binary_sha256": {
            n: digest(args.build / n)
            for n in [
                "cpu/libhyperblur.so",
                "pyramid.so",
                "rust.so",
                "recursive.so",
                "ij.jar",
                "PhotoBlur.class",
            ]
        },
    }
    (args.out / "settings.json").write_text(json.dumps(meta, indent=2) + "\n")
    print("Inputs ready, workers", cpus, flush=True)
    with ProcessPoolExecutor(max_workers=1, mp_context=mp.get_context("spawn")) as pool:
        edges = pool.submit(probes, cpus[0], args.build, choices).result()
    write(args.out / "edges.csv", edges)
    print("Width probes", len(edges), flush=True)
    cal = stage(args, records[:30], cpus, choices, "cal")
    chosen = select(cal, edges)
    (args.out / "selection.json").write_text(json.dumps(chosen, indent=2) + "\n")
    print("Frozen", chosen, flush=True)
    stage(args, records[30:], cpus, chosen, "test")
    solo = {s: chosen[s] for s in ("16", "64")}
    stage(args, records[30::20], cpus[:1], solo, "solo")


if __name__ == "__main__":
    main()
