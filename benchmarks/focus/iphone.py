"""Build the live feed for an iPhone and optionally package a signed Test Lab app."""

import os
from pathlib import Path
import plistlib
import shutil
import subprocess as sp
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'ports'))
from sign_ios import sign_ios


def build_ios(app, here, flags, *, signed):
    team = os.environ.get("HB_DEVELOPMENT_TEAM")
    if signed and not team:
        raise ValueError("Set HB_DEVELOPMENT_TEAM to your Apple developer team ID")
    ios = app / "ios"
    shutil.copyfile(here.parent / "ports/AppDelegate.swift", ios / "Runner/AppDelegate.swift")
    info = ios / "Runner/Info.plist"
    plist = plistlib.loads(info.read_bytes())
    plist.update(
        CFBundleURLTypes=[dict(CFBundleURLSchemes=["firebase-game-loop"])],
        LSApplicationQueriesSchemes=["firebase-game-loop-complete"],
        FlutterDeepLinkingEnabled=False,
        CADisableMinimumFrameDurationOnPhone=True,
        UIRequiresFullScreen=True,
        UIStatusBarHidden=True,
    )
    for key in ("UISupportedInterfaceOrientations", "UISupportedInterfaceOrientations~ipad"):
        plist[key] = ["UIInterfaceOrientationLandscapeRight", "UIInterfaceOrientationLandscapeLeft"]
    info.write_bytes(plistlib.dumps(plist))
    # Let Flutter configure the defines, then let Xcode sign all embedded code.
    sp.run(
        [
            "flutter", "build", "ios", "--release", "--no-pub", "--no-codesign",
            *(["--config-only"] if signed else []), *flags,
        ],
        cwd=app, check=True,
    )
    if not signed:
        return
    study = "strips" if "--dart-define=HB_STRIPS=true" in flags else "feed"
    if "--dart-define=HB_LIVE=true" in flags:
        study = "live"
    if "--dart-define=HB_JOINED=true" in flags:
        study = "joined"
    if "--dart-define=HB_WIDGET=true" in flags:
        study = "widget"
    sign_ios(ios, "Runner", team, app / "build" / f"focus-{study}.ipa", workspace=True)
