"""Record source/mask validation samples and hashes. Requires Pillow."""

import json
from hashlib import sha256

from PIL import Image
from setup import DATA, OUT

result = {}
for path in sorted((OUT / "fixtures").glob("*.png")):
    with Image.open(path) as img:
        width = int(path.name.split("-")[0])
        height = width * 9 // 16
        assert img.size == (width, height)
        rgba = img.convert("RGBA")
        key = path.stem
        entry = {"sha256": sha256(path.read_bytes()).hexdigest()}
        if "edge" not in key:
            channel = 3 if key.endswith("-mask") else 0
            entry["values"] = [
                rgba.getpixel(((2 * x + 1) * width // 64, (2 * y + 1) * height // 36))[
                    channel
                ]
                for y in range(18)
                for x in range(32)
            ]
        result[key] = entry
assert len(result) == 16
(DATA / "fixtures.json").write_text(json.dumps(result, sort_keys=True) + "\n")
