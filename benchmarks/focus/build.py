"""Build the live Flutter benchmark in a local, disposable project."""

import shutil
import subprocess as sp
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
APP = Path.home() / "Library/Caches/HyperBlur/hb_focus"
BIN = APP / "build/macos/Build/Products/Profile/hb_focus.app/Contents/MacOS/hb_focus"
DATA = ROOT / "benchmarks/results/focus"


def build(android=False, *, ios=False):
    if ios and (android or not {"strips", "feed", "live", "joined", "widget"}.intersection(sys.argv)):
        raise ValueError("Use ios with strips, feed, live, joined or widget")
    app = APP.with_name("hb_focus_ios") if ios else APP
    flags = [
        f"--dart-define=HB_{study.upper()}=true"
        for study in [
            "extended",
            "stress",
            "paired",
            "continuous",
            "bilinear",
            "material",
            "families",
            "overlap",
            "speed",
            "panel",
            "minimax",
            "updates",
            "density",
            "pan",
            "smooth",
            "mobile",
            "blend",
            "feed",
            "strips",
            "live",
            "joined",
            "widget",
            "confirm",
        ]
        if study in sys.argv
    ]
    if len(flags) > 1:
        raise ValueError("Select one experiment per build")
    if not (app / ("ios" if ios else "macos")).exists():
        sp.run(
            [
                "flutter",
                "create",
                "--no-pub",
                "--platforms=ios" if ios else "--platforms=macos,android",
                "--org",
                "org.hyperblur",
                "--project-name",
                "hb_focus",
                app,
            ],
            check=True,
        )
    (app / "pubspec.yaml").write_text(f"""name: hb_focus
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
    - light.frag
    - probe.frag
    - material.frag
    - wipe.frag
    - means.frag
    - direct.frag
""")
    scene = (HERE.parent / "live/scenes.frag").read_text()
    if any(s in sys.argv for s in ("pan", "smooth", "mobile")):
        scene = "#define HB_PAN\n" + scene
    (app / "scenes.frag").write_text(scene)
    sys.path.insert(0, str(HERE.parent / "ports/gles"))
    from direct import direct

    (app / "direct.frag").write_text(
        direct((ROOT / "shaders/hyperblur_sparse.frag").read_text())
    )
    if not ios:
        shutil.copyfile(
            HERE.parent / "live/MainFlutterWindow.swift",
            app / "macos/Runner/MainFlutterWindow.swift",
        )
    for asset in (
        "light.frag",
        "probe.frag",
        "material.frag",
        "wipe.frag",
        "means.frag",
    ):
        shutil.copy(HERE / asset, app / asset)
    for name in [
        "main.dart",
        "glass.dart",
        "patterns.dart",
        "updates.dart",
        "blend.dart",
        "feed.dart",
        "widget.dart",
    ]:
        shutil.copyfile(HERE / name, app / "lib" / name)
    if android:
        src = app / "android/app/src/main"
        kotlin = (
            (HERE.parent / "ports/MainActivity.kt")
            .read_text()
            .replace("hb_replay", "hb_focus")
        )
        (src / "kotlin/org/hyperblur/hb_focus/MainActivity.kt").write_text(kotlin)
        manifest = src / "AndroidManifest.xml"
        text = manifest.read_text()
        if "TEST_LOOP" not in text:
            loop = """<intent-filter>
                <action android:name="com.google.intent.action.TEST_LOOP"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <data android:mimeType="application/javascript"/>
            </intent-filter>"""
            text = text.replace("</activity>", loop + "\n        </activity>", 1)
            text = text.replace(
                "android:launchMode=",
                'android:screenOrientation="landscape" android:launchMode=',
            )
            manifest.write_text(text)
    sp.run(["flutter", "pub", "get"], cwd=app, check=True)
    if ios:
        from iphone import build_ios

        build_ios(app, HERE, flags, signed="--sign" in sys.argv)
    elif android:
        sp.run(
            [
                "flutter",
                "build",
                "apk",
                "--release",
                "--no-pub",
                "--target-platform=android-arm64",
                *flags,
            ],
            cwd=app,
            check=True,
        )
        (ROOT / "build/ports").mkdir(exist_ok=True, parents=True)
        shutil.copyfile(
            app / "build/app/outputs/flutter-apk/app-release.apk",
            ROOT / "build/ports/focus.apk",
        )
    else:
        sp.run(
            ["flutter", "build", "macos", "--profile", "--no-pub", *flags],
            cwd=app,
            check=True,
        )


if __name__ == "__main__":
    build("android" in sys.argv, ios="ios" in sys.argv)
