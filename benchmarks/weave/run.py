"""Build and run the isolated Flutter macOS profile lab."""

import argparse
import json
import os
import shutil
import subprocess as sp
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
APP = Path.home() / "Library/Caches/HyperBlur/hb_weave_live"
BIN = (
    APP
    / "build/macos/Build/Products/Profile/hb_weave_live.app/Contents/MacOS/hb_weave_live"
)
OUT = ROOT / "build/weave"
METHODS = "weave,fused,twin,minimax,eight,dense,engine,small,linear"


def build(revision):
    if not (APP / "macos").exists():
        sp.run(
            [
                "flutter",
                "create",
                "--no-pub",
                "--platforms=macos",
                "--org",
                "org.hyperblur",
                "--project-name",
                "hb_weave_live",
                APP,
            ],
            check=True,
        )
    package = APP / "package"
    for sub in ("lib", "shaders"):
        shutil.copytree(ROOT / sub, package / sub, dirs_exist_ok=True)
    shutil.copy(ROOT / "pubspec.yaml", package)
    if revision in ("first", "square"):
        shutil.copy(
            HERE / "square.frag", package / "shaders/hyperblur_weave_filter.frag"
        )
    if revision == "first":
        shutil.copy(HERE / "initial.frag", package / "shaders/hyperblur_weave.frag")
    (APP / "pubspec.yaml").write_text(f"""name: hb_weave_live
version: 1.0.0+1
publish_to: none
environment:
  sdk: '>=3.8.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
  hyperblur:
    path: {package}
flutter:
  shaders:
    - scenes.frag
    - probe.frag
    - lanes.frag
  assets:
    - tiles.metal
    - pass.metal
    - alpine_golden.jpg
    - tokyo_neon.jpg
""")
    for name in ("alpine_golden.jpg", "tokyo_neon.jpg"):
        shutil.copy(ROOT / "docs/assets" / name, APP)
    shutil.copy(HERE / "main.dart", APP / "lib")
    shutil.copy(HERE / "fine.dart", APP / "lib")
    shutil.copy(HERE / "paired.dart", APP / "lib")
    shutil.copy(HERE / "probe.frag", APP)
    shutil.copy(HERE / "architecture/lanes.frag", APP)
    (APP / "lib/architecture").mkdir(exist_ok=True)
    shutil.copy(HERE / "architecture/lanes.dart", APP / "lib/architecture")
    shutil.copy(HERE.parent / "live/scenes.frag", APP)
    shutil.copy(HERE / "architecture/tiles.metal", APP)
    shutil.copy(HERE / "architecture/tiles.dart", APP / "lib/architecture")
    (APP / "lib/impeller").mkdir(exist_ok=True)
    shutil.copy(HERE / "impeller/pass.dart", APP / "lib/impeller")
    shutil.copy(HERE / "impeller/pass.metal", APP)
    window = (HERE.parent / "live/MainFlutterWindow.swift").read_text()
    (APP / "macos/Runner/MainFlutterWindow.swift").write_text(
        window.replace("Glass in Motion", "Weave").replace(
            "super.awakeFromNib()",
            "super.awakeFromNib()\n    MetalTiming.shared.install(on: controller)\n    TileStudy().install(controller)\n    PassStudy.shared.install(controller)",
        )
        + (HERE / "MetalTiming.swift").read_text()
        + (HERE / "impeller/CheckLayer.swift").read_text()
        + (HERE / "impeller/Pass.swift").read_text()
        + (HERE / "architecture/AppleTiles.swift").read_text()
        + (HERE / "architecture/Output.swift").read_text()
        + (HERE / "architecture/TileStudy.swift").read_text()
    )
    sp.run(["flutter", "pub", "get"], cwd=APP, check=True)
    sp.run(["flutter", "build", "macos", "--no-pub", "--profile"], cwd=APP, check=True)


def run(args):
    if args.action == "present":
        args.methods = "manyOnTile,inlineLinear,linearGroup,pyramid"
    if args.action.startswith("tile"):
        args.methods = "stable"
    if args.methods == METHODS and args.action in ("play", "fine"):
        args.methods = "stable,area,minimax,engine,weave"
    if args.methods == METHODS and args.action == "live":
        args.methods = "stable,minimax,engine,clear"
    if args.methods == METHODS and args.action == "fields":
        args.methods = METHODS.replace(",engine", "")
    env = dict(
        os.environ,
        HB_ACTION=args.action,
        HB_GROUPS=str(args.groups),
        HB_INTERVALS=str(args.intervals),
        HB_DIRECT=str(int(args.direct)),
        HB_SEED=str(args.seed),
        HB_METAL=str(int(args.metal)),
        HB_MIRROR=str(int(args.mirror)),
        HB_CAPTURE=str(int(args.capture)),
        HB_QUARTERS=str(int(args.quarters)),
        HB_WIDTH=str(args.width),
        HB_SIGMA=str(args.sigma),
        HB_METHODS=args.methods,
        HB_REPEAT=str(args.repeat),
        HB_PAIRED=str(int(args.paired)),
        HB_RESIDENT=str(int(args.resident)),
        HB_SCENE=str(args.scene),
        HB_SAMPLES=str(args.samples),
    )
    if args.action == "play":
        sp.run([BIN], env=env, check=True)
        return
    with tempfile.TemporaryDirectory() as tmp:
        log = Path(tmp) / "log"
        with log.open("w") as stream:
            proc = sp.Popen([BIN], env=env, stdout=stream, stderr=sp.STDOUT)
            start = time.monotonic()
            try:
                while True:
                    text = log.read_text()
                    if "WEAVE_DONE " in text:
                        break
                    if (
                        "WEAVE_FAILED" in text
                        or "Unhandled Exception" in text
                        or proc.poll() is not None
                        or time.monotonic() - start > 600
                    ):
                        raise RuntimeError(text[-3600:])
                    time.sleep(0.15)
            finally:
                if proc.poll() is None:
                    proc.terminate()
                proc.wait()
        src = Path(text.split("WEAVE_DONE ")[-1].splitlines()[0])
        dest = OUT / (args.name or f"{args.action}-{args.width}-{args.sigma}")
        data = json.loads((src / "data.json").read_text())
        assert data["width"] == args.width and data["sigma"] == args.sigma
        shutil.copytree(src, dest, dirs_exist_ok=True)
        if (
            src.parent.name in ("T", "tmp")
            and "org.hyperblur.hbWeaveLive" in src.parts
            and src.name.startswith("weave_")
        ):
            shutil.rmtree(src)
        print(dest)
        print(data["widths"])


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument(
        "action",
        choices=[
            "build",
            "quality",
            "live",
            "play",
            "export",
            "fields",
            "fine",
            "tiles",
            "tileQuality",
            "tileMotion",
            "present",
        ],
    )
    p.add_argument("--methods", default=METHODS)
    p.add_argument("--width", default=1920, type=int)
    p.add_argument("--sigma", default=64, type=int)
    p.add_argument("--repeat", default=3, type=int)
    p.add_argument("--direct", action="store_true")
    p.add_argument("--intervals", type=int, choices=[254, 255, 256], default=255)
    p.add_argument("--groups", type=int, choices=[1, 2, 4, 8], default=4)
    p.add_argument("--samples", default=96, type=int)
    p.add_argument("--revision", choices=["first", "square", "weave"], default="weave")
    p.add_argument("--seed", type=int, default=812)
    p.add_argument("--capture", action="store_true")
    p.add_argument("--quarters", action="store_true")
    p.add_argument("--mirror", action="store_true")
    p.add_argument("--metal", action="store_true")
    p.add_argument("--paired", action="store_true")
    p.add_argument("--resident", action="store_true")
    p.add_argument("--scene", type=int, choices=[0, 1, 2], default=0)
    p.add_argument("--name")
    args = p.parse_args()
    targets = args.methods.split(",")
    passes = {"chip", "write", "layer", "tent", "tent8"}.intersection(targets)
    if args.intervals != 255 and "tent8" not in passes:
        p.error("--intervals only changes tent8")
    if args.capture and not (
        args.direct
        and args.action in ("quality", "fine")
        and passes.intersection({"layer", "tent", "tent8"})
        and set(targets) <= passes | {"enginePaint"}
    ):
        p.error(
            "--capture needs a direct quality or fine trial with layer, tent or tent8 and direct controls"
        )
    if args.quarters and args.action != "fine":
        p.error("--quarters is for the fine-pattern trial")
    if args.mirror and not (
        args.action == "live"
        and args.direct
        and args.metal
        and args.paired
        and passes.intersection({"layer", "tent", "tent8"})
    ):
        p.error(
            "--mirror needs a paired direct Metal live trial including layer, tent or tent8"
        )
    if passes - {"chip"} and not args.direct:
        p.error("write, layer, tent and tent8 require --direct")
    if passes and (
        args.action not in ("live", "quality", "fine", "play")
        or args.resident
        or args.sigma != 64
        or args.width % 32
        or args.width < 960
    ):
        p.error(
            "Use chip with a fresh image at sigma 64, width >= 960 divisible by 32, in live, quality, fine or play"
        )
    if "enginePaint" in targets and (
        args.action not in ("live", "quality", "fine") or args.resident
    ):
        p.error("Use enginePaint with a fresh scene in live, quality or fine")
    if args.direct and (args.action not in ("live", "quality", "fine") or not passes):
        p.error(
            "Use --direct for live, quality or fine with chip, write, layer, tent or tent8 in --methods"
        )
    if (args.paired or args.resident or args.metal) and args.action != "live":
        p.error("--metal, --paired and --resident apply to live only")
    if (args.action.startswith("tile") or args.action == "present") and (
        args.sigma != 64
        or args.width < 960
        or args.width % 2
        or (args.width * 9 // 16) % 2
    ):
        p.error(
            "The Metal study needs sigma 64, even dimensions and at least 960 pixels of width"
        )
    if args.samples < 2 or args.repeat < 1 or (args.paired and args.samples % 4):
        p.error(
            "Use positive rounds, at least two samples and a multiple of four when paired"
        )
    if args.action == "build":
        build(args.revision)
    else:
        run(args)
