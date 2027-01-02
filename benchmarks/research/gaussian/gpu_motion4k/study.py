"""Repeatable final experiments. Keep independent launches in separate files."""

import os
import subprocess
import sys
import time
from datetime import UTC, datetime
from pathlib import Path

D = Path(os.environ.get("D", "."))
ROOT = Path(os.environ.get("A", "/tmp/hb64da-speed/authors"))
OUT = Path(os.environ.get("OUT", "results/final"))
PHOTOS = ["library", "neon", "skyline", "duck", "peaks", "kyoto"]
SEEDS = [3049, 9091, 18041]
FAST = "splat32_rt"
SMOOTH = "splatTwo_rt"
COMMON = f"mps,{FAST},{SMOOTH},splatQuad_rt,t4_rt"
BASE = (
    "live_rt,live_cs,inline_rt,tile_rt,weighted_rt,dense,joint,reverse,dense_rt,joint_rt,reverse_rt"
)
MAIN = COMMON + "," + BASE + ",splat32_cs,splatTwo_cs,splatP2_f_rt"
SECOND = COMMON + ",live_rt,live_cs,inline_rt,weighted_rt,dense_rt"
SIZES = [
    (3840, 2160, 64),
    (1920, 1080, 64),
    (3840, 2160, 32),
    (3840, 2160, 48),
    (3840, 2160, 96),
    (1280, 720, 64),
]
OUT.mkdir(parents=True, exist_ok=True)


def load():
    # Record aggregate utilization and largest process only, no user command lines.
    rows = subprocess.check_output(["ps", "-Ao", "pcpu="]).split()
    values = list(map(float, rows))
    return round(sum(values), 1), max(values)


def bench(w, h, s, mode, seed, additional=None):
    path = OUT / f"{mode}-{w}-{s}-{seed}.csv"
    methods = (
        MAIN
        if (w, s) == (3840, 64)
        else SECOND
        if s == 64
        else COMMON + (",live_rt" if s == 48 else "") + (",splat16_rt" if s == 32 else "")
    )
    if additional:
        methods = additional
    n = (96 if mode == "time" else 48) if (w, s) == (3840, 64) else 60
    warm = 18 if mode == "time" else 12
    source = ROOT if w == 3840 else D / str(w)
    args = [str(D / "run"), mode, str(w), str(h), str(s), methods, str(seed), str(warm), str(n)]
    args.extend(str(source / (name + ".rgba")) for name in PHOTOS)
    with open(OUT / "load.log", "a") as log:
        while True:
            total, top = load()
            if top < 85 and total < 260:
                break
            print("wait", total, top, file=log, flush=True)
            time.sleep(2)
        with path.open("w") as f:
            print(
                datetime.now(UTC).isoformat(),
                path.name,
                "start",
                total,
                top,
                file=log,
                flush=True,
            )
            pr = subprocess.Popen(args, stdout=f)
            while True:
                try:
                    ret = pr.wait(timeout=0.65)
                    break
                except subprocess.TimeoutExpired:
                    print(path.name, "cpu", *load(), file=log, flush=True)
            if ret:
                raise RuntimeError((args, ret))


def timings():
    for idx, seed in enumerate(SEEDS):
        for w, h, s in SIZES:
            modes = ["time", "batch"] if (w, s) == (3840, 64) else ["time"]
            for mode in modes[:: (-1 if idx == 1 else 1)]:
                bench(w, h, s, mode, seed)


def capture(job, methods, s, *extra):
    target = OUT / ("-".join(map(str, [job, s, *extra])) + ".csv")
    script = "quality.py" if job in ("stills", "edges", "stripes") else "motion.py"
    with target.open("w") as f:
        print(target.name, file=sys.stderr, flush=True)
        subprocess.run(
            [sys.executable, script, job, methods, str(s), *map(str, extra)], stdout=f, check=True
        )


def quality():
    comparison = COMMON + ",live_rt,weighted_rt,dense_rt"
    capture("edges", MAIN, 64)
    capture("stripes", comparison, 64, 33)
    capture("patterns", comparison + ",joint_rt,reverse_rt,splatA64_rt,splatProbe_rt", 64, 33)
    capture("fractional", comparison, 64, 65)
    capture("width", COMMON, 32, 65)
    capture("pan", comparison, 64, 33, "library", "neon", "skyline")
    capture("stills", MAIN, 64, 3840, 2160)
    capture("stills", comparison, 64, 1920, 1080)
    capture("stills", COMMON + ",live_rt", 64, 1919, 1079, "library", "duck")
    for s in (32, 48, 96):
        m = COMMON + (",live_rt" if s == 48 else "") + (",splat16_rt" if s == 32 else "")
        capture("edges", m, s)
        capture("stripes", m, s, 17)
        capture("stills", m, s, 3840, 2160)


def extra():
    for seed in (433, 667, 1009):
        bench(3840, 2160, 32, "time", seed, "mps,splat16_rt,splat16Two_rt,splatTwo_rt,t4_rt")
        bench(
            3840, 2160, 64, "time", seed, "mps,live,live_rt,splat32,splat32_rt,splatTwo,splatTwo_rt"
        )
    capture("edges", "mps,splat16Two_rt", 32)
    capture("stripes", "mps,splat16Two_rt", 32, 33)
    capture("stills", "mps,splat16Two_rt", 32, 3840, 2160)
    capture("patterns", "mps,splat16Two_rt", 32, 33)


def fine():
    methods = "mps,splat16Two_rt,splat16Three_rt,t4_rt"
    for seed in (851, 1471, 2077):
        bench(3840, 2160, 32, "time", seed, methods)
    capture("patterns", methods, 32, 33)
    capture("edges", methods, 32)
    capture("stripes", methods, 32, 33)
    capture("stills", methods, 32, 3840, 2160)


if __name__ == "__main__":
    if "D" not in os.environ:
        raise SystemExit("Set D to the build directory")
    for task in sys.argv[1:] or ["timings", "quality"]:
        {"timings": timings, "quality": quality, "extra": extra, "fine": fine}[task]()
