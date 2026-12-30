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


def build(android=False):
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
            "confirm",
        ]
        if study in sys.argv
    ]
    if len(flags) > 1:
        raise ValueError("Select one experiment per build")
    if not (APP / "macos").exists():
        sp.run(
            [
                "flutter",
                "create",
                "--no-pub",
                "--platforms=macos,android",
                "--org",
                "org.hyperblur",
                "--project-name",
                "hb_focus",
                APP,
            ],
            check=True,
        )
    (APP / "pubspec.yaml").write_text(f"""name: hb_focus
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
    (APP / "scenes.frag").write_text(scene)
    sys.path.insert(0, str(HERE.parent / "ports/gles"))
    from direct import direct

    (APP / "direct.frag").write_text(
        direct((ROOT / "shaders/hyperblur_sparse.frag").read_text())
    )
    shutil.copyfile(
        HERE.parent / "live/MainFlutterWindow.swift",
        APP / "macos/Runner/MainFlutterWindow.swift",
    )
    for asset in (
        "light.frag",
        "probe.frag",
        "material.frag",
        "wipe.frag",
        "means.frag",
    ):
        shutil.copy(HERE / asset, APP / asset)
    for name in [
        "main.dart",
        "glass.dart",
        "patterns.dart",
        "updates.dart",
        "blend.dart",
        "feed.dart",
    ]:
        shutil.copyfile(HERE / name, APP / "lib" / name)
    if android:
        src = APP / "android/app/src/main"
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
    sp.run(["flutter", "pub", "get"], cwd=APP, check=True)
    if android:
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
            cwd=APP,
            check=True,
        )
        (ROOT / "build/ports").mkdir(exist_ok=True, parents=True)
        shutil.copyfile(
            APP / "build/app/outputs/flutter-apk/app-release.apk",
            ROOT / "build/ports/focus.apk",
        )
    else:
        sp.run(
            ["flutter", "build", "macos", "--profile", "--no-pub", *flags],
            cwd=APP,
            check=True,
        )


if __name__ == "__main__":
    build("android" in sys.argv)
