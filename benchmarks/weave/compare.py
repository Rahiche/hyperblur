"""Compare both Weave paths on full Flutter output PNGs."""

import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image


def compare(folder):
    def pixels(name, method):
        return np.asarray(
            Image.open(folder / f"{name}-{method}.png").convert("RGBA"), dtype=np.int16
        )

    measurements = {}
    for scene in ("edge", "orbit", "tide", "drift", "alpine_golden", "tokyo_neon"):
        delta = pixels(scene, "joined") - pixels(scene, "weave")
        measurements[scene] = {
            "peak": int(np.max(np.abs(delta))),
            "mae": round(float(np.abs(delta).mean()), 6),
            "different": int((delta != 0).any(axis=2).sum()),
            "pixels": int(np.prod(delta.shape[:2])),
        }
    print(folder, measurements)
    (folder / "comparison.json").write_text(json.dumps(measurements, indent=2) + "\n")


if __name__ == "__main__":
    for path in sys.argv[1:]:
        compare(Path(path))
