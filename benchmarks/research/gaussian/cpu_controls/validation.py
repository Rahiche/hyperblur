"""Check the independent algebraic rows against real 8-bit receivers."""

import sys
from pathlib import Path

import numpy as np
from study import render

from trial import Methods
from witness import MODES, build


def validate(t, b, m, out, gallery, v):
    lab = Methods(t, b, m, out, v)
    rng = np.random.default_rng(27443)
    count = 0
    high = 0
    for s in [24, 32, 40.1, 64, 96]:
        for mode in MODES:
            coeff = build(s, mode)[1:17]
            # Binary edges, random stripes, and signs of impulse differences.
            for raw in [
                rng.integers(2, size=2048, dtype=np.uint8) * 255,
                (np.arange(2048) >= 1043).astype(np.uint8) * 255,
                ((coeff[5] - np.roll(coeff[4], 1)) > 0).astype(np.uint8) * 255,
            ]:
                x = np.broadcast_to(raw[None, :, None], (80, 2048, 4)).copy()
                x[:, :, 3] = 255
                ideal = coeff @ raw
                for side in [0, 1]:
                    source = (
                        x if not side else np.ascontiguousarray(x.transpose(1, 0, 2))
                    )
                    output = render(lab, source, s, str(mode))
                    real = (output[40, :, 0] if not side else output[:, 40, 0])[
                        1024:1040
                    ]
                    err = np.max(abs(real - ideal))
                    assert err < 0.515, (s, mode, side, err)
                    high = max(high, err)
                    count += len(real)
    print(
        f"{count} pixel predictions, largest absolute difference {high:.8f} levels including rounding"
    )


if __name__ == "__main__":
    validate(*map(Path, sys.argv[1:7]))
