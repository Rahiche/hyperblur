"""Untimed verification of every held-out RGB value against a second oracle."""

import argparse
import csv
import math
import multiprocessing as mp
import os
import zipfile
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

from benchmark import Precision
from oracle import oracle
from policy import SIGMAS
from run import coordinates, np, quality, reference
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

METHODS = ("precise", "imagej", "imagej-tight")


def errors(image, ref):
    err = np.abs(image[:, :, :3] - ref)
    border = np.concatenate((err[0], err[-1], err[:, 0], err[:, -1]))
    mse = (err**2).mean()
    return dict(
        psnr=10 * math.log10(255**2 / mse),
        edge_rmse=np.sqrt((border**2).mean()),
        max=err.max(),
        nonnearest=np.count_nonzero(err > 0.5),
        p99=np.quantile(err, 0.99, overwrite_input=True),
    )


def worker(cpu, build, archive, records):
    os.sched_setaffinity(0, {cpu})
    bench = Precision(build, {str(s): METHODS for s in SIGMAS})
    rows = []
    with zipfile.ZipFile(archive) as z:
        for j, record in enumerate(records):
            i = int(record["index"])
            src, bgr = inputs(verified_source(z, record))
            bench.source(src["u8"])
            xs, ys = coordinates(W, i), coordinates(H, i // 7)
            for s in SIGMAS:
                ref = oracle(bgr, s)
                dense = reference(bgr, xs, ys, s)
                delta = float(np.max(np.abs(ref[np.ix_(ys, xs)] - dense)))
                check(delta < 1e-9, "Independent reference mismatch")
                for name in METHODS:
                    _, image = bench.apply_one(s, name)
                    measured = quality(image, dense, xs, ys)
                    row = dict(i=i, sigma=s, name=name, oracle_gap=delta)
                    row.update(errors(image, ref))
                    for k, v in zip(("psnr", "p99", "max", "edge_rmse"), measured):
                        row["sample_" + k] = v
                    rows.append(row)
            if (j + 1) % 15 == 0:
                wins = []
                for offset in (1, 2):
                    wins.append(
                        sum(
                            a["psnr"] >= b["psnr"]
                            and a["p99"] <= b["p99"]
                            and a["edge_rmse"] <= b["edge_rmse"]
                            for a, b in zip(rows[::3], rows[offset::3])
                        )
                    )
                print(
                    "Full", cpu, j + 1, "photos", wins, "of", len(rows) // 3, flush=True
                )
    bench.close()
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("build", "archive", "out"):
        parser.add_argument("--" + key, type=Path, required=True)
    args = parser.parse_args()
    check(digest(args.archive) == ZIP_SHA, "Archive digest")
    with (DATA / "manifest.csv").open() as stream:
        records = list(csv.DictReader(stream))[30:]
    cpus = cores()
    rows = []
    with ProcessPoolExecutor(
        max_workers=len(cpus), mp_context=mp.get_context("spawn")
    ) as pool:
        jobs = [
            pool.submit(worker, cpu, args.build, args.archive, records[k :: len(cpus)])
            for k, cpu in enumerate(cpus)
        ]
        for job in jobs:
            rows.extend(job.result())
    check(len(rows) == 4500, "Missing full frames")
    write(
        args.out / "full.csv",
        sorted(rows, key=lambda r: (r["i"], r["sigma"], r["name"])),
    )


if __name__ == "__main__":
    main()
