"""Sign a device build using the selected Xcode team, preserving embedded signatures."""

from pathlib import Path
import subprocess as sp
import tempfile


def sign_ios(ios, name, team, output, *, workspace=False):
    project = (
        ["-workspace", f"{name}.xcworkspace"]
        if workspace else ["-project", f"{name}.xcodeproj"]
    )
    derived = output.parent / "iphone-derived"
    sp.run(
        [
            "xcodebuild", *project, "-scheme", name,
            "-configuration", "Release", "-sdk", "iphoneos",
            "-destination", "generic/platform=iOS", "-derivedDataPath", derived,
            "-allowProvisioningUpdates", f"DEVELOPMENT_TEAM={team}",
            "CODE_SIGN_STYLE=Automatic", "CODE_SIGN_IDENTITY=Apple Development", "build",
        ],
        cwd=ios, check=True,
    )
    runner = derived / "Build/Products/Release-iphoneos" / f"{name}.app"
    if not (runner / "embedded.mobileprovision").is_file():
        raise RuntimeError("Xcode did not embed a provisioning profile")
    # Keep the signed app outside the repository. Never replace its signature
    # with an ad hoc identity or include Finder resource forks in the IPA.
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        dest = Path(tmp) / "Payload" / runner.name
        dest.parent.mkdir()
        sp.run(["ditto", "--norsrc", "--noextattr", runner, dest], check=True)
        sp.run(["codesign", "--verify", "--deep", "--strict", dest], check=True)
        sp.run(
            ["ditto", "-c", "-k", "--norsrc", "--noextattr", "--keepParent",
             "Payload", "signed.ipa"],
            cwd=tmp, check=True,
        )
        (Path(tmp) / "signed.ipa").replace(output)
    print(output)
