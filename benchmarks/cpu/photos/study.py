"""Fresh native library replay of the frozen DIV2K calibration and test split (Linux)."""

import argparse
import csv
import ctypes as ct
import hashlib
import json
import os
import platform
import random
import sys
import time
import zipfile
from concurrent.futures import ProcessPoolExecutor, as_completed
from pathlib import Path
from statistics import median

from run import (
    DATA,
    FAST,
    QUALITY,
    SIGMAS,
    Filters,
    bind,
    coordinates,
    crop,
    cv,
    encode,
    np,
    opencv,
    quality,
    reference,
)

W, H = 1344, 864
ZIP_SHA = "9d0b9c463f6e35b6c62cc6a930ee2224f670b34c1df841a57670f9acf0f6c335"
TICK = time.perf_counter_ns


def check(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def digest(path):
    with open(path, "rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def write(path, rows):
    with open(path, "x", newline="") as f:
        out = csv.DictWriter(f, fieldnames=rows[0], lineterminator="\n")
        out.writeheader()
        out.writerows(rows)


def methods(mode, s):
    i = SIGMAS.index(s)
    options = ["hb", f"q{QUALITY[mode][i]}", FAST[mode][i], "blender", "blender-native"]
    # Additional fixed quality controls where the nearest grid differs from the fastest match.
    t = (4, 8, 8, 16, 16)[i]
    if t != QUALITY[mode][i]:
        options.append(f"q{t}")
    return options


def cores():
    seen = set()
    cpus = []
    for cpu in sorted(os.sched_getaffinity(0)):
        key = Path(f"/sys/devices/system/cpu/cpu{cpu}/topology/thread_siblings_list").read_text()
        if key not in seen:
            seen.add(key)
            cpus.append(cpu)
    return cpus[:4]


class Study(Filters):
    def __init__(self, build):
        super().__init__(build / "cpu/libhyperblur.so", build / "blender/blender.so", W, H)
        self.normalize = bind(
            ct.CDLL(str((build / "normalize.so").resolve())),
            "normalize4",
            None,
            ct.c_void_p,
            ct.c_void_p,
            ct.c_int,
        )
        for s in SIGMAS:
            self.prepare(s)
        cv.setNumThreads(1)
        cv.ocl.setUseOpenCL(False)
        check(cv.getNumThreads() == 1 and not cv.ocl.useOpenCL(), "Non-CPU or threaded OpenCV")
        test = np.arange(H * W * 4, dtype=np.uint8).reshape(H, W, 4)
        self.normalize(test.ctypes.data, self.fin.ctypes.data, test.size)
        check(np.array_equal(self.fin, test.astype(np.float32) / 255), "Conversion error")

    def timed(self, src, s, method, mode):
        jpeg = mode == "jpeg"
        out = self.bgr if method[0] == "r" else self.dst
        start = TICK()
        if jpeg:
            src = cv.imdecode(src, cv.IMREAD_COLOR)
            if method[0] != "r":
                src = cv.cvtColor(src, cv.COLOR_BGR2BGRA)
        decoded = TICK()
        if method == "hb":
            status = self.apply(
                self.plans[s], src.ctypes.data, src.strides[0], out.ctypes.data, out.strides[0]
            )
            check(status == 0, "Native blur failed")
        elif method.startswith("blender"):
            if method == "blender-native":
                self.normalize(src.ctypes.data, self.fin.ctypes.data, src.size)
            else:
                cv.multiply(src, (1 / 255.0,) * 4, dst=self.fin, dtype=cv.CV_32F)
            entered = TICK()
            self.blender(self.fin.ctypes.data, self.fout.ctypes.data, W, H, s)
            exited = TICK()
            cv.convertScaleAbs(self.fout, dst=out, alpha=255)
        else:
            opencv(src, s, int(method[1:]), method[0], out)
        filtered = TICK()
        if jpeg:
            out = encode(out, 90)
        end = TICK()
        core = exited - entered if method.startswith("blender") else filtered - decoded
        return out, (
            (end - start) / 1e6,
            (decoded - start) / 1e6,
            (filtered - decoded) / 1e6,
            core / 1e6,
            (end - filtered) / 1e6,
        )


def decoded(out, mode):
    arr = cv.imdecode(out, cv.IMREAD_COLOR) if mode == "jpeg" else out
    check(arr.shape[:2] == (H, W) and arr.dtype == np.uint8, "Bad dimensions or type")
    return arr


def inputs(stream):
    bgr = cv.imdecode(stream, cv.IMREAD_COLOR)
    check(bgr.shape == (H, W, 3), "Bad source dimensions")
    return {"jpeg": stream, "u8": cv.cvtColor(bgr, cv.COLOR_BGR2BGRA)}, bgr


def probe(study):
    rows = []
    for shift in (0, 3, 8, 13, 16, 21, 25, 30):
        a = np.zeros((H, W, 3), np.uint8)
        a[:, W // 2 + shift :, 0] = 255
        a[H // 2 + shift :, :, 1] = 255
        a[:, :, 2] = a[:, :, 0]
        inp, _ = inputs(encode(a, 95))
        for mode, src in inp.items():
            for s in SIGMAS:
                for method in methods(mode, s):
                    u = decoded(study.timed(src, s, method, mode)[0], mode)

                    def sigma(line):
                        y = np.maximum.accumulate(line.astype(np.float64) / 255)
                        lo, hi = np.interp([0.1, 0.9], y, np.arange(len(y)))
                        return round((hi - lo) / 2.5631031310892, 5)

                    rows.append(
                        {
                            "mode": mode,
                            "sigma": s,
                            "name": method,
                            "shift": shift,
                            "x": sigma(u[H // 4, :, 0]),
                            "y": sigma(u[:, W // 4, 1]),
                        }
                    )
    return rows


def verified_source(archive, r):
    name = f"DIV2K_train_HR/{int(r['DIV2K']):04d}.png"
    blob = archive.read(name)
    check(hashlib.sha256(blob).hexdigest() == r["source_sha256"], name + " source mismatch")
    img = cv.imdecode(np.frombuffer(blob, np.uint8), cv.IMREAD_COLOR)
    stream = encode(crop(img, W, H), 95)
    check(hashlib.sha256(stream).hexdigest() == r["jpeg_sha256"], name + " crop or codec mismatch")
    return stream


def work(cpu, records, config, stage):
    os.sched_setaffinity(0, {cpu})
    study = Study(config.build)
    reps = 2 if stage == "cal" else 3
    sigmas = (16, 64) if stage == "solo" else SIGMAS
    rows = []
    with zipfile.ZipFile(config.archive) as z:
        for j, r in enumerate([records[0], *records]):
            i = int(r["index"])
            src, bgr = inputs(verified_source(z, r))
            xs, ys = coordinates(W, i), coordinates(H, i // 7)
            rng = random.Random(721223 + i)
            groups = [(m, s) for m in ("u8", "jpeg") for s in sigmas]
            rng.shuffle(groups)
            targets = {}
            for mode, s in groups:
                if j and s not in targets:
                    targets[s] = reference(bgr, xs, ys, s)
                names = methods(mode, s)
                trials = {n: [] for n in names}
                errors = {}
                for rep in range(reps if j else 1):
                    rng.shuffle(names)
                    for name in names:
                        out, ts = study.timed(src[mode], s, name, mode)
                        trials[name].append(ts)
                        if j and rep == reps - 1:
                            errors[name] = quality(decoded(out, mode), targets[s], xs, ys)
                if j:
                    for name, measurements in trials.items():
                        row = {"i": i, "cpu": cpu, "mode": mode, "sigma": s, "name": name}
                        for key, v in zip(("psnr", "p99", "max", "edge_rmse"), errors[name]):
                            row[key] = round(float(v), 5)
                        for k, key in enumerate(["ms", "decode", "filter", "core", "encode"]):
                            row[key] = (
                                round(median(v[k] for v in measurements), 5)
                                if k not in (1, 4) or mode == "jpeg"
                                else ""
                            )
                        row.update(
                            {f"t{rep}": round(v[0], 5) for rep, v in enumerate(measurements)}
                        )
                        rows.append(row)
            if j and (j % 10 == 0 or j == len(records)):
                print(f"{stage} CPU {cpu} {j}/{len(records)} verified photos", flush=True)
    study.close()
    return rows


def stage(config, manifest, cpus, label):
    started = TICK()
    with ProcessPoolExecutor(max_workers=len(cpus)) as pool:
        work_items = [
            pool.submit(work, c, manifest[j :: len(cpus)], config, label)
            for j, c in enumerate(cpus)
        ]
        rows = [row for item in as_completed(work_items) for row in item.result()]
    rows.sort(key=lambda r: (r["i"], r["mode"], r["sigma"], r["name"]))
    write(config.out / (label + ".csv"), rows)
    print(f"{label} {len(rows)} records, {(TICK() - started) / 1e9:.1f} seconds", flush=True)
    for mode in ("u8", "jpeg"):
        for s in SIGMAS:
            line = []
            for name in methods(mode, s):
                group = [r for r in rows if (r["mode"], r["sigma"], r["name"]) == (mode, s, name)]
                if group:
                    line.append(
                        f"{name} {median(r['ms'] for r in group):.3f}/{median(r['psnr'] for r in group):.3f}"
                    )
            if line:
                print(label, mode, s, " ".join(line), flush=True)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--build", type=Path, required=True)
    p.add_argument("--archive", type=Path, required=True)
    p.add_argument("--out", type=Path, required=True)
    args = p.parse_args()
    args.out.mkdir(parents=True, exist_ok=False)
    cpus = cores()
    check(len(cpus) == 4, "Requires at least four physical cores")
    with (DATA / "manifest.csv").open() as f:
        records = list(csv.DictReader(f))
    check(
        [int(r["DIV2K"]) for r in records] == random.Random(431706).sample(range(1, 801), 330),
        "Manifest mismatch",
    )
    check(digest(args.archive) == ZIP_SHA, "Wrong DIV2K archive")
    print("Archive verified, CPU affinity", cpus, flush=True)
    meta = {
        "cpus": cpus,
        "system": platform.system(),
        "arch": platform.machine(),
        "python": sys.version.split()[0],
        "numpy": np.__version__,
        "opencv": cv.__version__,
        "ipp": cv.ipp.useIPP(),
        "threads": cv.getNumThreads(),
        "opencv_optimized": cv.useOptimized(),
        "opencl": cv.ocl.useOpenCL(),
        "archive_sha256": ZIP_SHA,
        "binary_sha256": {
            n: digest(args.build / n)
            for n in ["cpu/libhyperblur.so", "blender/blender.so", "normalize.so"]
        },
        "settings": {m: {str(s): methods(m, s) for s in SIGMAS} for m in ["u8", "jpeg"]},
    }
    (args.out / "settings.json").write_text(json.dumps(meta, indent=2) + "\n")
    study = Study(args.build)
    write(args.out / "edges.csv", probe(study))
    study.close()
    print("Measured all phase/width controls", flush=True)
    stage(args, records[:30], cpus, "cal")
    stage(args, records[30:], cpus, "test")
    stage(args, records[30::20], cpus[:1], "solo")


if __name__ == "__main__":
    main()
