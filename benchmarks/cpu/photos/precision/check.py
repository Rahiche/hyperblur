"""Exercise PRECISE on the host CPU and compare to portable and FP64 builds."""

import argparse
import sys
from pathlib import Path

from oracle import oracle
from policy import SIGMAS
from run import np
from study import check

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "dispatch"))
from parity import render


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("native", type=Path)
    parser.add_argument("portable", type=Path)
    args = parser.parse_args()
    rng = np.random.default_rng(2716)
    peak = 0
    perimeter_peak = 0
    n = 0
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
        for s in (16, 21.375, 32, 48, 63.875, 64, 96, 129.125, 1024):
            native, a = render(args.native, src, w, h, s, 3)
            portable, b = render(args.portable, src, w, h, s, 3)
            check(native.startswith("precise-"), "Unexpected native backend")
            check(portable == "precise-portable", "Expected a SIMD-off build")
            delta = np.abs(a - b)
            check(delta.max() <= 1 and delta.mean() < 0.01, "Backend disagreement")
            if s in SIGMAS:
                ref = oracle(src[:, 1 : 4 * w + 1].reshape(h, w, 4), s)
                for out in (a, b):
                    err = np.abs(out.reshape(h, w, 4) - ref)
                    peak = max(peak, err.max())
                    perimeter_peak = max(
                        perimeter_peak, err[[0, -1]].max(), err[:, [0, -1]].max()
                    )
            n += 1
    print(native, portable, n, "cases. Peak", peak, "perimeter", perimeter_peak)
    check(peak < 0.501 and perimeter_peak < 0.500000001, "Unexpected rounding error")


if __name__ == "__main__":
    main()
