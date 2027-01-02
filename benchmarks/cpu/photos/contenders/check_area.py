"""Untimed whole-frame AVX2 validation against a direct NumPy implementation."""

import argparse
import ctypes as ct
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from run import bind, np
from selection import SIGMAS, menu
from verify import check

H, W = 864, 1344


def matrix(n, s, t, u):
    # Evaluate each knot against the whole conceptual sequence of area blocks.
    # First and last entries contain actual edge pixels, extended indefinitely.
    variance = s * s - t * t / 12 - u * u / 6
    centers = (np.arange(2 + n // u) - 0.5) * u
    reach = 4 * np.sqrt(variance)
    k = np.arange(-50, n // t + 50)
    diff = centers[:, None] - (k[None, :] + 0.5) * t
    mask = (k >= np.floor((centers[:, None] - reach) / t - 0.5)) & (
        k <= np.ceil((centers[:, None] + reach) / t - 0.5)
    )
    weights = np.exp(-0.5 * diff**2 / variance) * mask
    weights /= weights.sum(axis=1, keepdims=True)
    return np.column_stack(
        (
            weights[:, k < 0].sum(axis=1),
            weights[:, (k >= 0) & (k < n // t)],
            weights[:, k >= n // t].sum(axis=1),
        )
    )


def direct(src, s, t, u):
    padded = np.pad(src, ((t, t), (t, t), (0, 0)), mode="edge")
    blocks = padded.reshape(H // t + 2, t, W // t + 2, t, 4).mean(axis=(1, 3))
    gy, gx = matrix(H, s, t, u), matrix(W, s, t, u)
    out = np.empty_like(src)
    xs = (np.arange(W) + 0.5) / u + 0.5
    ys = (np.arange(H) + 0.5) / u + 0.5
    left, top = xs.astype(int), ys.astype(int)
    fx, fy = xs - left, (ys - top)[:, None]
    for channel in range(4):
        knots = gy @ blocks[:, :, channel] @ gx.T
        lines = (1 - fx) * knots[:, left] + fx * knots[:, left + 1]
        out[:, :, channel] = np.rint((1 - fy) * lines[top] + fy * lines[top + 1]).clip(
            0, 255
        )
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("library", type=Path)
    parser.add_argument(
        "settings", type=Path, help="Append validation to results/settings.json"
    )
    args = parser.parse_args()
    lib = ct.CDLL(str(args.library.resolve()))
    p, i = ct.c_void_p, ct.c_int
    create = bind(lib, "area_create", p, i, i, i, i, i)
    apply = bind(lib, "area_run", None, p, p, p)
    release = bind(lib, "area_free", None, p)
    src = np.random.default_rng(327).integers(0, 256, (H, W, 4), dtype=np.uint8)
    src[: H // 2, : W // 2, :3] = 0
    src[:, :3, :3] = 255
    src[-1, :, :3] = [255, 0, 5]
    src[:, :, 3] = 255
    dst = np.empty_like(src)
    checks = []
    for s in SIGMAS:
        for name in menu(s):
            if not name.startswith("area"):
                continue
            t, u = map(int, name[4:].split("x"))
            plan = create(W, H, t, u, s)
            check(plan, "Invalid plan")
            dst.fill(0)
            apply(plan, src.ctypes.data, dst.ctypes.data)
            release(plan)
            diff = np.abs(dst.astype(np.int16) - direct(src, s, t, u))
            check(
                diff.max() <= 1 and diff.mean() < 0.01 and dst[:, :, 3].min() == 255,
                "Area mismatch",
            )
            checks.append(
                {
                    "sigma": s,
                    "name": name,
                    "max": int(diff.max()),
                    "mean": float(diff.mean()),
                }
            )
    meta = json.loads(args.settings.read_text())
    meta["area_validation"] = checks
    args.settings.write_text(json.dumps(meta, indent=2) + "\n")
    print(
        len(checks),
        "full-image comparisons. Worst mean absolute error",
        max(r["mean"] for r in checks),
    )


if __name__ == "__main__":
    main()
