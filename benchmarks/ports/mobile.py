"""Assemble local apps with Firebase Test Lab game-loop entry points."""

import os
import plistlib
import shutil
import subprocess as sp
import sys
from pathlib import Path

from setup import APP, FLAGS, HERE, MODE, OUT, prepare

FILTER = """<intent-filter>
                <action android:name="com.google.intent.action.TEST_LOOP"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <data android:mimeType="application/javascript"/>
            </intent-filter>"""


def plist(file):
    d = plistlib.loads(file.read_bytes()) if file.exists() else {}
    d["CFBundleURLTypes"] = [{"CFBundleURLSchemes": ["firebase-game-loop"]}]
    d["LSApplicationQueriesSchemes"] = ["firebase-game-loop-complete"]
    if file.parent.name == "Replay.app":
        sdk = sp.check_output(
            ["xcrun", "--sdk", "iphoneos", "--show-sdk-version"], text=True
        ).strip()
        build = sp.check_output(
            ["xcrun", "--sdk", "iphoneos", "--show-sdk-build-version"], text=True
        ).strip()
        xcode = sp.check_output(["xcodebuild", "-version"], text=True).split()
        d.update(
            DTPlatformName="iphoneos",
            DTPlatformVersion=sdk,
            DTPlatformBuild=build,
            DTSDKName="iphoneos" + sdk,
            DTSDKBuild=build,
            DTXcodeBuild=xcode[-1],
            DTXcode=xcode[1].replace(".", "").ljust(4, "0"),
        )
        d.update(
            CFBundleExecutable="Replay",
            CFBundleDisplayName="Replay",
            CFBundleIdentifier="org.hyperblur.nativeReplay",
            CFBundleName="Replay",
            CFBundleVersion="1",
            CFBundleShortVersionString="1.0",
            CFBundlePackageType="APPL",
            CFBundleSupportedPlatforms=["iPhoneOS"],
            UIDeviceFamily=[1, 2],
            MinimumOSVersion="16.0",
            LSRequiresIPhoneOS=True,
            UILaunchScreen={},
        )
    file.write_bytes(plistlib.dumps(d))


def ipa(app, name):
    stage = APP.parent / "ports" / name
    dest = stage / "Payload" / app.name
    if dest.exists():
        shutil.rmtree(dest)
    shutil.copytree(app, dest, symlinks=True)
    identity = os.environ.get("HB_SIGN_IDENTITY", "-")
    entitlements = HERE / "Replay.entitlements"
    if identity != "-":
        entitlements = Path(os.environ["HB_ENTITLEMENTS"]).resolve()
        shutil.copyfile(os.environ["HB_PROFILE"], dest / "embedded.mobileprovision")
    for framework in dest.glob("Frameworks/*.framework"):
        sp.run(["codesign", "--force", "--sign", identity, framework], check=True)
    sp.run(
        [
            "codesign",
            "--force",
            "--sign",
            identity,
            "--entitlements",
            entitlements,
            dest,
        ],
        check=True,
    )
    sp.run(["codesign", "--verify", "--deep", "--strict", dest], check=True)
    sp.run(
        [
            "ditto",
            "-c",
            "-k",
            "--norsrc",
            "--noextattr",
            "--keepParent",
            "Payload",
            OUT / (name + ".ipa"),
        ],
        cwd=stage,
        check=True,
    )


def flutter():
    prepare(False)
    src = APP / "android/app/src/main"
    manifest = src / "AndroidManifest.xml"
    text = manifest.read_text()
    if "TEST_LOOP" not in text:
        manifest.write_text(
            text.replace("</activity>", FILTER + "\n        </activity>", 1)
        )
    shutil.copy(HERE / "MainActivity.kt", src / "kotlin/org/hyperblur/hb_replay")
    shutil.copy(HERE / "AppDelegate.swift", APP / "ios/Runner")
    plist(APP / "ios/Runner/Info.plist")


if __name__ == "__main__":
    target = sys.argv[1]
    if target == "prepare":
        flutter()
    elif target == "flutter-android":
        sp.run(
            [
                "flutter",
                "build",
                "apk",
                "--release",
                "--target-platform=android-arm64",
                "--no-pub",
                *FLAGS,
            ],
            cwd=APP,
            check=True,
        )
        shutil.copy(
            APP / "build/app/outputs/flutter-apk/app-release.apk", OUT / (MODE + ".apk")
        )
    elif target == "flutter-ios":
        sp.run(
            [
                "flutter",
                "build",
                "ios",
                "--release",
                "--no-codesign",
                "--no-pub",
                *FLAGS,
            ],
            cwd=APP,
            check=True,
        )
        ipa(APP / "build/ios/iphoneos/Runner.app", MODE)
    elif target in ["ios", "mac", "sim"]:
        sdk = {"ios": "iphoneos", "sim": "iphonesimulator", "mac": "macosx"}[target]
        binary = (OUT if target == "mac" else APP.parent / "ports") / {
            "ios": "Replay.app/Replay",
            "sim": "sim/Replay.app/Replay",
            "mac": "mac-replay",
        }[target]
        binary.parent.mkdir(exist_ok=True, parents=True)
        triple = "arm64-apple-ios16.0" if target == "ios" else "arm64-apple-macosx13.0"
        if target == "sim":
            triple = "arm64-apple-ios16.0-simulator"
        sp.run(
            [
                "xcrun",
                "--sdk",
                sdk,
                "swiftc",
                "-O",
                "-target",
                triple,
                "-parse-as-library",
                HERE / "Apple.swift",
                "-o",
                binary,
            ],
            check=True,
        )
        if target != "mac":
            plist(binary.parent / "Info.plist")
            shutil.copytree(
                OUT / "fixtures", binary.parent / "fixtures", dirs_exist_ok=True
            )
            if target == "sim":
                info = binary.parent / "Info.plist"
                settings = plistlib.loads(info.read_bytes())
                settings["CFBundleSupportedPlatforms"] = ["iPhoneSimulator"]
                settings["DTPlatformName"] = "iphonesimulator"
                settings["DTSDKName"] = (
                    "iphonesimulator" + settings["DTPlatformVersion"]
                )
                info.write_bytes(plistlib.dumps(settings))
                sp.run(
                    ["codesign", "--force", "--sign", "-", binary.parent], check=True
                )
            else:
                ipa(binary.parent, "native")
