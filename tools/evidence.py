"""Read and verify HyperBlur's original results without running a device or cloud job."""
import argparse
from contextlib import nullcontext
import csv
import gzip
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
LEVELS = ROOT / "research/levels"
PIXELS = ROOT / "cpu/trials/pixels"


def sha256(paths):
    digest = hashlib.sha256()
    for path in paths:
        with path.open("rb") as f:
            for block in iter(lambda: f.read(1024 * 1024), b""):
                digest.update(block)
    return digest.hexdigest()


def require(test, message):
    if not test:
        raise ValueError(message)


def verify_manifest(manifest, base):
    count = 0
    for line in manifest.read_text(encoding="utf-8").splitlines():
        expected, name = line.split("  ", 1)
        path = base / name
        require(sha256([path]) == expected, f"Checksum mismatch: {path}")
        count += 1
    require(count, f"Empty manifest: {manifest}")
    return count


def pixels(target):
    # The original filenames sometimes describe identical byte arrays.
    with (PIXELS.parent / "intermediates.csv").open(newline="") as f:
        rows = list(csv.DictReader(f))
    verified = {}
    for row in rows:
        key, name = row["sha256"], row["path"]
        dest = None
        if target:
            dest = (target / name).resolve()
            require(dest.is_relative_to(target.resolve()), f"Invalid path {name}")
            dest.parent.mkdir(parents=True, exist_ok=True)
        if key not in verified:
            pieces = sorted(PIXELS.glob(key + ".gz*"))
            require(pieces, f"No data for {name}")
            with tempfile.TemporaryFile() as joined:
                for part in pieces:
                    with part.open("rb") as src:
                        shutil.copyfileobj(src, joined)
                joined.seek(0)
                digest = hashlib.sha256()
                size = 0
                with gzip.GzipFile(fileobj=joined) as raw, (
                    dest.open("xb") if dest else nullcontext()
                ) as output:
                    for block in iter(lambda: raw.read(1024 * 1024), b""):
                        digest.update(block)
                        size += len(block)
                        if output:
                            output.write(block)
                require(digest.hexdigest() == key, f"Damaged data for {name}")
                verified[key] = (size, dest)
        elif dest:
            with verified[key][1].open("rb") as src, dest.open("xb") as output:
                shutil.copyfileobj(src, output)
        require(verified[key][0] == int(row["bytes"]), f"Size mismatch for {name}")
    print(f"{len(rows)} CPU files verified from {len(verified)} unique streams")


def replay():
    def run(*args, **kwargs):
        subprocess.run(args, cwd=ROOT, check=True, **kwargs)

    python = sys.executable
    for script in ["benchmarks/focus/feed_report.py", "benchmarks/video_flutter/report.py",
                   "benchmarks/video_flutter/playback_report.py",
                   "benchmarks/fold/study/report.py", "benchmarks/fold/systems/report.py",
                   "benchmarks/fold/layers/report.py"]:
        run(python, "-B", script, stdout=subprocess.DEVNULL)
        print(f"{script} passed", flush=True)
    findings = ROOT / "metal/HyperBlur Findings"
    for directory, script, reference, args in [
        ("CPU", "verify.py", "checked.csv", []),
        ("Single blur", "single.py", "stats.txt", ["iphone.csv"]),
    ]:
        base = findings / directory
        result = subprocess.check_output([python, "-B", script, *args], cwd=base, text=True)
        require(result == (base / reference).read_text(), f"Mismatch in {directory}")
        print(f"{directory} passed")
    with tempfile.TemporaryDirectory() as temp:
        # The variable blur analyzer writes its tables next to the input files.
        bench = ROOT / "native/HyperBlurMetal/Bench"
        scratch = Path(temp) / "Bench"
        (scratch / "Results").mkdir(parents=True)
        shutil.copy(bench / "summarize.py", scratch)
        for run_name in ("confirm", "survey"):
            for kind in ("times", "quality"):
                shutil.copy(bench / "Results" / f"{run_name}-{kind}.csv", scratch / "Results")
        run(python, "-B", scratch / "summarize.py", "survey", "confirm", stdout=subprocess.DEVNULL)
        for name in ("paired.csv", "agreement.csv", "quality.csv", "speed.csv"):
            require((scratch / "Results" / name).read_bytes() ==
                    (bench / "Results" / name).read_bytes(), f"Variable blur mismatch: {name}")
        print("Variable blur passed", flush=True)
    run("bash", LEVELS / "field-checks/reproduce.sh")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["check", "replay", "pixels"])
    parser.add_argument("--output", type=Path, help="Destination for decoded CPU pixels")
    args = parser.parse_args()
    if args.action == "check":
        n = verify_manifest(ROOT / "research/results.sha256", ROOT)
        print(f"{n} files verified")
    elif args.action == "pixels":
        if args.output:
            args.output.mkdir(parents=True, exist_ok=False)
        pixels(args.output)
    else:
        require(not sys.flags.optimize and not os.environ.get("PYTHONOPTIMIZE"),
                "Enable Python assertions before replaying the original tests")
        replay()


if __name__ == "__main__":
    main()
