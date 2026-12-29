"""Generate the exact inputs for every renderer or run the Flutter replay."""

import os
import shutil
import subprocess as sp
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
APP = Path.home() / "Library/Caches/HyperBlur/hb_replay"
OUT = ROOT / "build/ports"
DATA = ROOT / "benchmarks/results/ports"
FITTED = os.environ.get("HB_FITTED") == "1"
MODE = "fitted" if FITTED else "flutter"
FLAGS = ["--dart-define=HB_FITTED=true"] if FITTED else []


def prepare(export):
    if not (APP / "macos").exists():
        sp.run(
            [
                "flutter",
                "create",
                "--no-pub",
                "--platforms=macos,ios,android",
                "--org",
                "org.hyperblur",
                "--project-name",
                "hb_replay",
                APP,
            ],
            check=True,
        )
    spec = f"""name: hb_replay
version: 1.0.0+1
publish_to: none
environment:
  sdk: '>=3.8.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
  hyperblur:
    path: {ROOT}
flutter:
  shaders:
    - scenes.frag
"""
    if not export:
        spec += "  assets:\n    - fixtures/\n"
        shutil.copytree(OUT / "fixtures", APP / "fixtures", dirs_exist_ok=True)
    (APP / "pubspec.yaml").write_text(spec)
    for f in ["scenes.frag", "surface.dart", "main.dart"]:
        dst = (
            APP / f
            if f.endswith("frag")
            else APP / "lib" / ("live.dart" if f == "main.dart" else f)
        )
        dst.write_text(
            (HERE.parent / "live" / f)
            .read_text()
            .replace("part of 'main.dart';", "part of 'live.dart';")
        )
    shutil.copyfile(HERE / "replay.dart", APP / "lib/main.dart")
    sp.run(["flutter", "pub", "get"], cwd=APP, check=True)


def mac(export):
    sp.run(
        ["flutter", "build", "macos", "--profile", "--no-pub", *FLAGS],
        cwd=APP,
        check=True,
    )
    binary = (
        APP
        / "build/macos/Build/Products/Profile/hb_replay.app/Contents/MacOS/hb_replay"
    )
    log = OUT / "flutter.log"
    with log.open("w") as stream:
        proc = sp.Popen(
            [binary],
            stdout=stream,
            stderr=sp.STDOUT,
            env=dict(os.environ, HB_EXPORT="yes" if export else "no"),
        )
        try:
            for _ in range(600):
                text = log.read_text()
                if "HB_EXPORT " in text:
                    result = Path(text.split("HB_EXPORT ")[-1].splitlines()[0])
                    if export:
                        shutil.copytree(result, OUT / "fixtures", dirs_exist_ok=True)
                    else:
                        shutil.copy(result, DATA / ("mac-" + MODE + ".json"))
                    return
                if (
                    proc.poll() is not None
                    or "HB_FAILED" in text
                    or "Unhandled Exception" in text
                ):
                    raise RuntimeError(text[-2000:])
                time.sleep(0.2)
            raise TimeoutError(text[-1000:])
        finally:
            if proc.poll() is None:
                proc.terminate()
            proc.wait()


if __name__ == "__main__":
    OUT.mkdir(exist_ok=True, parents=True)
    DATA.mkdir(exist_ok=True, parents=True)
    mode = sys.argv[1]
    prepare(mode == "export")
    if mode in ("export", "mac"):
        mac(mode == "export")
