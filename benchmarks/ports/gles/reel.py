"""A short original AVC fixture with exact pixel crops and three scene cuts."""

from pathlib import Path
import hashlib
import subprocess as sp

here = Path(__file__).resolve().parent
root = here.parents[2]
reel = here / "reel.mp4"


def encode():
    cmd = ["ffmpeg", "-v", "error", "-y"]
    chains = []
    for i, name in enumerate(["orbit-glass", "dashboard", "ribbon-grid", "frequency"]):
        cmd += ["-ss", "1", "-i", str(root / f"docs/demos/comparisons/{name}-4k.mp4")]
        chains.append(
            f"[{i}:v]trim=end_frame=32,crop=1920:1080:960:540,setpts=PTS-STARTPTS[v{i}]"
        )
    chains.append("[v0][v1][v2][v3]concat=n=4:v=1:a=0[v]")
    sp.run(
        [
            *cmd,
            "-filter_complex",
            ";".join(chains),
            "-map",
            "[v]",
            "-an",
            "-c:v",
            "libx264",
            "-threads",
            "4",
            "-crf",
            "16",
            "-preset",
            "veryfast",
            "-profile:v",
            "high",
            "-level:v",
            "4.1",
            "-bf",
            "0",
            "-g",
            "32",
            "-keyint_min",
            "32",
            "-sc_threshold",
            "0",
            "-pix_fmt",
            "yuv420p",
            "-colorspace",
            "bt709",
            "-movflags",
            "+faststart",
            reel,
        ],
        check=True,
    )
    print(hashlib.sha256(reel.read_bytes()).hexdigest(), reel.stat().st_size)


if __name__ == "__main__":
    encode()
