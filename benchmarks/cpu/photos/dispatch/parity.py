"""Compare the dispatched and portable C APIs on awkward image layouts."""

import argparse
import ctypes as ct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from run import Filters, bind, np
from study import check


def render(library, src, w, h, sigma, mode):
    f = Filters(library, None, w, h)
    create = bind(
        f.hb,
        "hyperblur_plan_create_ex",
        ct.c_int,
        ct.c_int,
        ct.c_int,
        ct.c_double,
        ct.c_int,
        ct.POINTER(ct.c_void_p),
    )
    backend = bind(f.hb, "hyperblur_plan_backend", ct.c_char_p, ct.c_void_p)
    plan = ct.c_void_p()
    check(create(w, h, sigma, mode, ct.byref(plan)) == 0, "Creation failed")
    img = src.copy()
    data = img.ctypes.data + 1
    stride = img.strides[0]
    check(f.apply(plan, data, stride, data, stride) == 0, "Apply failed")
    name = backend(plan).decode()
    f.destroy(plan)
    check(np.array_equal(img[:, 0], src[:, 0]), "Overwrote prefix")
    check(np.array_equal(img[:, 1 + 4 * w :], src[:, 1 + 4 * w :]), "Overwrote padding")
    return name, img[:, 1 : 1 + 4 * w].astype(np.int16)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("native", type=Path)
    parser.add_argument("portable", type=Path)
    args = parser.parse_args()
    rng = np.random.default_rng(2716)
    n = 0
    peak = 0
    for w, h in [
        (1, 1),
        (1, 79),
        (67, 1),
        (2, 7),
        (7, 8),
        (9, 15),
        (19, 17),
        (33, 31),
        (143, 197),
        (257, 331),
        (641, 383),
        (1344, 864),
    ]:
        src = rng.integers(0, 256, (h, 4 * w + 9), dtype=np.uint8)
        for sigma in (16, 21.375, 32, 48, 63.875, 64, 96, 129.125, 1024):
            for mode in (0, 1):
                native, a = render(args.native, src, w, h, sigma, mode)
                portable, b = render(args.portable, src, w, h, sigma, mode)
                check(portable == "area-portable", "Expected a SIMD-off build")
                delta = np.abs(a - b)
                check(
                    delta.max() <= 1 and delta.mean() <= 0.01,
                    "Portable output mismatch",
                )
                peak = max(peak, int(delta.max()))
                n += 1
    print(native, portable, n, "in-place cases, max gap", peak)


if __name__ == "__main__":
    main()
