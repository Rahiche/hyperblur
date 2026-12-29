"""Create a reproducible, local Flutter profile app using the local package and a procedural background."""
import subprocess as sp
import shutil
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
APP = Path.home()/'Library/Caches/HyperBlur/glass_motion'
BIN = APP/'build/macos/Build/Products/Profile/glass_motion.app/Contents/MacOS/glass_motion'


def build():
    if not (APP/'macos').exists():
        sp.run(['flutter','create','--no-pub','--platforms=macos','--project-name','glass_motion',APP],check=True)
    (APP/'pubspec.yaml').write_text(f"""name: glass_motion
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
""")
    shutil.copyfile(HERE/'scenes.frag',APP/'scenes.frag')
    for name in ('main.dart','surface.dart'):
        shutil.copyfile(HERE/name,APP/'lib'/name)
    shutil.copyfile(HERE/'MainFlutterWindow.swift',APP/'macos/Runner/MainFlutterWindow.swift')
    sp.run(['flutter','pub','get'],cwd=APP,check=True)
    sp.run(['flutter','build','macos','--profile','--no-pub'],cwd=APP,check=True)


if __name__=='__main__':
    build()
    print(BIN)
