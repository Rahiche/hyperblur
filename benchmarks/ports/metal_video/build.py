"""Compile and exercise native decoded-video kernels on a Mac or build for Test Lab."""

import argparse
import os
from pathlib import Path
import plistlib
import shutil
import subprocess as sp
import sys

from report import report

HERE = Path(__file__).resolve().parent
WORK = Path.home() / "Library/Caches/HyperBlur/hb_video"
sys.path.insert(0, str(HERE.parent))
from sign_ios import sign_ios


def project():
    info = dict(
        CFBundleExecutable="$(EXECUTABLE_NAME)",
        CFBundleIdentifier="$(PRODUCT_BUNDLE_IDENTIFIER)",
        CFBundleName="$(PRODUCT_NAME)",
        CFBundlePackageType="APPL",
        CFBundleVersion="1",
        CFBundleShortVersionString="1.0",
        CFBundleURLTypes=[dict(CFBundleURLSchemes=["firebase-game-loop"])],
        LSApplicationQueriesSchemes=["firebase-game-loop-complete"],
        LSRequiresIPhoneOS=True,
        UILaunchScreen={},
        UISupportedInterfaceOrientations=[
            "UIInterfaceOrientationLandscapeLeft",
            "UIInterfaceOrientationLandscapeRight",
        ],
    )
    (WORK / "Info.plist").write_bytes(plistlib.dumps(info))
    sp.run(["ruby", HERE / "project.rb"], cwd=WORK, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", choices=("mac", "ios"))
    parser.add_argument("--sign", action="store_true")
    parser.add_argument("--cells", action="store_true", help="Run the full-scene composition study")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    WORK.mkdir(parents=True, exist_ok=True)
    code = (HERE / "video.metal").read_text()
    if args.cells:
        code += (HERE / "cells.metal").read_text()
    (WORK / "video.metal").write_text(code)
    shutil.copyfile(HERE.parent / "gles/reel.mp4", WORK / "reel.mp4")
    if args.platform == "ios":
        project()
        if args.sign:
            sign_ios(WORK, "VideoApp", os.environ["HB_DEVELOPMENT_TEAM"], WORK / "video.ipa")
        else:
            sp.run(
                ["xcodebuild", "-project", "VideoApp.xcodeproj", "-scheme", "VideoApp",
                 "-configuration", "Release", "-sdk", "iphoneos", "-destination",
                 "generic/platform=iOS", "-derivedDataPath", WORK / "unsigned",
                 "CODE_SIGNING_ALLOWED=NO", "build"],
                cwd=WORK, check=True,
            )
        return
    if args.sign:
        parser.error("--sign requires ios")
    binary = WORK / "reel"
    sp.run(
        ["xcrun", "--sdk", "macosx", "clang++", "-std=c++17", "-O3", "-fobjc-arc",
         "-Wno-deprecated-declarations", "-framework", "AVFoundation", "-framework", "Metal",
         "-framework", "Foundation", "-framework", "CoreMedia", "-framework", "CoreVideo",
         HERE / "main.mm", "-o", binary],
        check=True,
    )
    output = args.output or WORK / "mac.json"
    raw = sp.check_output([binary, WORK])
    output.write_bytes(raw)
    report(output)


if __name__ == "__main__":
    main()
