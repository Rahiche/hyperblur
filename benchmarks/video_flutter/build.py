"""Build a disposable Flutter app that exercises the checked-out package."""

from pathlib import Path
import hashlib
import shutil
import subprocess as sp
import sys

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
PORTS = HERE.parent / "ports"


def build(ios, signed=False):
    player = "player" in sys.argv
    target = "ios" if ios else "android"
    app = Path.home() / "Library/Caches/HyperBlur" / ("hb_texture_" + target)
    app.parent.mkdir(exist_ok=True, parents=True)
    if not (app / target).exists():
        sp.run(
            [
                "flutter",
                "create",
                "--no-pub",
                "--platforms=" + target,
                "--org",
                "org.hyperblur",
                "--project-name",
                "hb_focus",
                app,
            ],
            check=True,
        )
    extra = (
        f"""  video_player: 2.14.1
  hyperblur_video_player:
    path: {ROOT}/packages/hyperblur_video_player
"""
        if player
        else ""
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
{extra}flutter:
  assets:
    - reel.mp4
""")
    shutil.copyfile(
        HERE
        / (
            "player.dart"
            if player
            else "pipeline.dart"
            if "pipeline" in sys.argv
            else "main.dart"
        ),
        app / "lib/main.dart",
    )
    src = PORTS / "gles/reel.mp4"
    print("AVC fixture", hashlib.sha256(src.read_bytes()).hexdigest())
    shutil.copyfile(src, app / "reel.mp4")
    sp.run(["flutter", "pub", "get"], cwd=app, check=True)
    if ios:
        sys.path.insert(0, str(HERE.parent / "focus"))
        from iphone import build_ios

        build_ios(app, HERE, ["--dart-define=HB_TEXTURE=true"], signed=signed)
        if signed:
            (app / "build/focus-feed.ipa").replace(app / "build/texture.ipa")
        return
    main = app / "android/app/src/main"
    (main / "kotlin/org/hyperblur/hb_focus/MainActivity.kt").write_text(
        (PORTS / "MainActivity.kt").read_text().replace("hb_replay", "hb_focus")
    )
    manifest = main / "AndroidManifest.xml"
    text = manifest.read_text()
    if "TEST_LOOP" not in text:
        loop = """<intent-filter>
          <action android:name="com.google.intent.action.TEST_LOOP"/>
          <category android:name="android.intent.category.DEFAULT"/>
          <data android:mimeType="application/javascript"/>
        </intent-filter>"""
        manifest.write_text(
            text.replace("</activity>", loop + "</activity>", 1).replace(
                "android:launchMode=",
                'android:screenOrientation="landscape" android:launchMode=',
                1,
            )
        )
    sp.run(
        [
            "flutter",
            "build",
            "apk",
            "--release",
            "--no-pub",
            "--target-platform=android-arm64",
            "--dart-define=HB_REDUCER="
            + (
                sys.argv[2]
                if len(sys.argv) > 2 and "pipeline" not in sys.argv and not player
                else "dense"
            ),
        ],
        cwd=app,
        check=True,
    )
    shutil.copyfile(
        app / "build/app/outputs/flutter-apk/app-release.apk", app / "build/texture.apk"
    )


if __name__ == "__main__":
    if sys.argv[1:] not in [
        ["android", "pipeline"],
        ["android", "player"],
        ["ios", "player", "--sign"],
        ["ios", "player"],
        ["android", "singlePass"],
        ["android", "stratified"],
        ["android"],
        ["ios"],
        ["ios", "--sign"],
    ]:
        raise SystemExit(
            "Select android [singlePass|stratified|pipeline|player], ios [player] [--sign]"
        )
    build("ios" in sys.argv, "--sign" in sys.argv)
