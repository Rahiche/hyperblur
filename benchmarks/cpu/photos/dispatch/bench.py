"""Run the frozen Linux photo protocol on the public area, fast and fitted plans."""

import argparse
import ctypes as ct
import json
import platform
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent), str(HERE.parent / "contenders")]
import arm_input
import study
from check_area import direct
from run import FAST, QUALITY, SIGMAS, bind, np
from study import H, W, check


def methods(mode, s):
    i = SIGMAS.index(s)
    q = QUALITY[mode][i]
    names = ["hb", "fitted", "throughput", f"q{q}", "blender-native", FAST[mode][i]]
    fine = (4, 8, 8, 16, 16)[i]
    if fine != q:
        names.append(f"q{fine}")
    return names


class Plans(study.Study):
    """Keep the original timers, conversion, materialization and scoring code."""

    def __init__(self, build):
        super().__init__(build)
        create = bind(
            self.hb,
            "hyperblur_plan_create_ex",
            ct.c_int,
            ct.c_int,
            ct.c_int,
            ct.c_double,
            ct.c_int,
            ct.POINTER(ct.c_void_p),
        )
        self.backend = bind(self.hb, "hyperblur_plan_backend", ct.c_char_p, ct.c_void_p)
        self.modes = {"hb": self.plans, "throughput": {}, "fitted": {}}
        for mode, key in [(1, "throughput"), (2, "fitted")]:
            for s in SIGMAS:
                plan = ct.c_void_p()
                check(create(W, H, s, mode, ct.byref(plan)) == 0, "Plan creation")
                self.modes[key][s] = plan
        want = {"aarch64": b"area-neon", "x86_64": b"area-avx2-fma"}[platform.machine()]
        for mode, plans in self.modes.items():
            for plan in plans.values():
                check(
                    self.backend(plan) == (b"fitted" if mode == "fitted" else want),
                    "Unexpected dispatch",
                )

    def timed(self, src, s, method, mode):
        if method in self.modes:
            self.plans = self.modes[method]
            method = "hb"
        return super().timed(src, s, method, mode)

    def close(self):
        for plans in self.modes.values():
            for plan in plans.values():
                self.destroy(plan)
            plans.clear()


def validate(build, out):
    # Cross-check materialized results on a frame with independent lanes,
    # random detail, a hard corner and actual guard pixels, outside all timers.
    runner = Plans(build)
    src = np.random.default_rng(327).integers(0, 256, (H, W, 4), dtype=np.uint8)
    src[: H // 2, : W // 2, :3] = 0
    src[:, :3, :3] = 255
    src[-1, :, :3] = [255, 0, 5]
    rows = []
    for s, t in zip(SIGMAS, (4, 8, 8, 16, 16)):
        for mode in ("hb", "throughput"):
            grid = (t, t)
            if mode == "throughput":
                grid = {48: (16, 16), 96: (16, 32)}.get(s, grid)
            dst = runner.timed(src, s, mode, "u8")[0]
            error = np.abs(dst.astype(np.int16) - direct(src, s, *grid))
            check(
                error.max() <= 1 and error.mean() < 0.01,
                "Unexpected reconstruction error",
            )
            rows.append(
                {
                    "sigma": s,
                    "mode": mode,
                    "grid": grid,
                    "max": int(error.max()),
                    "mean": float(error.mean()),
                    "backend": runner.backend(runner.plans[s]).decode(),
                }
            )
    runner.close()
    (out / "validation.json").write_text(json.dumps(rows, indent=2) + "\n")
    print(
        rows[0]["backend"],
        "full-frame checks",
        len(rows),
        max(row["mean"] for row in rows),
        flush=True,
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--archive", type=Path, required=True)
    parser.add_argument(
        "--jpeg", type=Path, help="Canonical enlarged calibration JPEG on Arm"
    )
    args = parser.parse_args()
    # Install the extra plan choices only for this entry point. The pinned
    # study and Arm input adapter use the Linux Python 3.13 fork default.
    study.Study = Plans
    study.methods = methods
    if args.jpeg:
        arm_input.main()
    else:
        study.main()
    validate(args.build, args.out)


if __name__ == "__main__":
    main()
