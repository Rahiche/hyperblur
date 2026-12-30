"""Use the actual package shader sources and fitted taps on GLES 3."""

import ast
from direct import direct
from pathlib import Path

here = Path(__file__).resolve().parent
root = here.parents[2]
dest = root / "build/ports/glass"
dest.mkdir(exist_ok=True, parents=True)
for name in (
    "moments",
    "project",
    "blend",
    "atlas",
    "block",
    "sparse",
    "wipe",
    "means",
    "scenes",
    "present",
):
    path = root / f"shaders/hyperblur_{name}.frag"
    if name in ("wipe", "means"):
        path = root / f"benchmarks/focus/{name}.frag"
    if name == "scenes":
        path = root / "benchmarks/live/scenes.frag"
    if name == "present":
        path = here / "present.frag"
    text = (
        path.read_text()
        .replace("#include <flutter/runtime_effect.glsl>", "")
        .replace("FlutterFragCoord()", "gl_FragCoord")
    )
    (dest / name).write_text(
        "#version 300 es\nprecision highp float;\nprecision highp sampler2D;\n" + text
    )

tables = (root / "lib/src/hyperblur_scale_tables.dart").read_text()
rows = ast.literal_eval(
    tables.split("  5: ", 1)[1].split("  7: ", 1)[0].strip().rstrip(",")
)
(dest / "taps").write_text(" ".join(str(n / (1 << 24)) for row in rows for n in row))

sparse = (dest / "sparse").read_text()
(dest / "direct").write_text(direct(sparse))

import sys

if "video" in sys.argv:
    from video.programs import build

    build(dest, root)
else:
    (dest / "reel.mp4").unlink(missing_ok=True)
if "split" in sys.argv:
    (dest / "split").write_text("split")
else:
    (dest / "split").unlink(missing_ok=True)
if "stages" in sys.argv:
    (dest / "stages").write_text("stages")
else:
    (dest / "stages").unlink(missing_ok=True)
