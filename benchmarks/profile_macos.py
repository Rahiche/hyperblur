"""Build and run the Flutter frame suite without changing example/."""
import argparse
import json
import subprocess
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("output", type=Path)
parser.add_argument("--offline", action="store_true")
parser.add_argument("--phase", action="store_true", help="Profile the 36 phase and cache cases at DPR 2")
args = parser.parse_args()
with tempfile.TemporaryDirectory(prefix="hb-profile-") as temp:
    project = Path(temp) / "blur_profile"
    subprocess.run(["flutter", "create", "--no-pub", "--platforms=macos",
                    "--project-name", "blur_profile", project], check=True)
    (project / "lib/main.dart").write_text((ROOT/"example/lib/benchmark.dart").read_text())
    (project / "pubspec.yaml").write_text(
        (ROOT/"example/pubspec.yaml").read_text().replace("path: ../", f"path: {ROOT}"))
    subprocess.run(["flutter", "pub", "get"] + (["--offline"] if args.offline else []),
                   cwd=project, check=True)
    subprocess.run(["flutter", "build", "macos", "--profile", "--no-pub"] +
                   (["--dart-define=HB_PHASE=true"] if args.phase else []),
                   cwd=project, check=True)
    binary = project / "build/macos/Build/Products/Profile/blur_profile.app/Contents/MacOS/blur_profile"
    log = Path(temp) / "profile.log"
    with log.open("w") as stream:
        process = subprocess.Popen([binary], stdout=stream, stderr=subprocess.STDOUT)
        try:
            for tick in range(420):
                if "HB_COMPLETE" in log.read_text():
                    break
                if process.poll() is not None:
                    raise RuntimeError("Profile app exited early")
                time.sleep(1)
            else:
                raise TimeoutError("Profile did not finish. Keep its window visible.")
        finally:
            if process.poll() is None:
                process.terminate()
            process.wait()
    rows = [json.loads(line.split("HB_FRAME_DATA ")[1])
            for line in log.read_text().splitlines() if "HB_FRAME_DATA " in line]
    if args.phase:
        assert rows[0]["dpr"] == 2, "Use a 2x display for sigma 64"
    assert len(rows) == (36 if args.phase else 44) and len({(r['width'], r['height'], r['dpr']) for r in rows}) == 1
    args.output.write_text("".join(json.dumps(row, separators=(",", ":")) + "\n" for row in rows))
    print(f"Saved {len(rows)} cases to {args.output}")
