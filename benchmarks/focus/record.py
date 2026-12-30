"""Capture the 100-drop app with its real wall clock and preserve missed frames."""

import bisect
import json
import subprocess as sp
from pathlib import Path

from run import run

from build import DATA, ROOT

SECONDS = 8
OUT = ROOT / "docs/demos/comparisons"


def record(key, width, material=False, families=False):
    dest = ROOT / "build/continuous" if material or families else OUT
    dest.mkdir(parents=True, exist_ok=True)
    method = "box5" if families else "gpuBox5" if material else "atlas"
    height = width * 9 // 16
    stem = "depth-five" if families else "liquid-focus" if material else "live-depth"
    path = dest / f"{stem}-{key}.mp4"
    scratch = path.with_suffix(".tmp.mp4")
    row = run("record", width, method, "8", 1, 100)
    assert (
        row["minRings"] < row["maxRings"]
        and row["width"] == row["sourceWidth"] == width
    )
    assert row["height"] == row["sourceHeight"] == height
    folder = Path(row.pop("folder"))
    assert folder.name.startswith("hb_focus_") and folder.is_dir()
    stamps = row["framesUs"]
    assert (
        sorted(set(stamps)) == stamps
        and stamps[0] < 200000
        and stamps[-1] > (SECONDS - 0.25) * 1e6
    )
    # Hold the most recent actual frame. Never compress a slow run in time.
    ix = [
        max(0, bisect.bisect_right(stamps, frame * 1000000 / 60) - 1)
        for frame in range(60 * SECONDS)
    ]
    row.update(method=method, count=8, seconds=SECONDS, used=len(set(ix)))
    print(
        stem,
        key,
        len(stamps),
        "readbacks,",
        row["used"],
        "distinct timestamps in 480 frames",
        flush=True,
    )
    rate = "8700k" if key == "4k" else "3800k"
    command = [
        "ffmpeg",
        "-v",
        "error",
        "-y",
        "-f",
        "rawvideo",
        "-pixel_format",
        "rgba",
        "-video_size",
        f"{width}x{height}",
        "-framerate",
        "60",
        "-i",
        "pipe:0",
        "-an",
        "-vf",
        "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p",
        "-c:v",
        "libx264",
        "-preset",
        "fast",
        "-crf",
        "18",
        "-maxrate",
        rate,
        "-bufsize",
        rate,
        "-colorspace",
        "bt709",
        "-color_primaries",
        "bt709",
        "-color_trc",
        "bt709",
        "-g",
        "60",
        "-movflags",
        "+faststart",
        scratch,
    ]
    with sp.Popen(command, stdin=sp.PIPE) as enc:
        prev = -1
        for i in ix:
            if prev != i:
                pixels = (folder / f"{stamps[i]}.rgba").read_bytes()
                assert len(pixels) == width * height * 4
                prev = i
            enc.stdin.write(pixels)
        enc.stdin.close()
        assert enc.wait() == 0
    scratch.replace(path)
    ((dest if material or families else DATA) / f"{stem}-{key}.json").write_text(
        json.dumps(row) + "\n"
    )
    if key == "1080p":
        sp.run(
            [
                "ffmpeg",
                "-v",
                "error",
                "-y",
                "-ss",
                "2.5",
                "-i",
                path,
                "-frames:v",
                "1",
                "-vf",
                "scale=960:540",
                "-q:v",
                "2",
                dest / f"{stem}.jpg",
            ],
            check=True,
        )
    for stamp in stamps:
        (folder / f"{stamp}.rgba").unlink()
    folder.rmdir()


if __name__ == "__main__":
    import argparse

    parser = argparse.ArgumentParser()
    parser.add_argument("resolution", nargs="?", choices=("1080p", "4k"))
    variant = parser.add_mutually_exclusive_group()
    variant.add_argument("--material", action="store_true")
    variant.add_argument("--families", action="store_true")
    args = parser.parse_args()

    for key, width in [("1080p", 1920), ("4k", 3840)]:
        if args.resolution in (None, key):
            record(key, width, args.material, args.families)
