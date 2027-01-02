"""Prepare a separate copy of HyperBlur's existing paired benchmark with the sdk control."""
from pathlib import Path
import sys,shutil
base=Path(sys.argv[1]).resolve()
lab=Path('lab').resolve()
for folder in ['lib','shaders','benchmarks/weave']:
 shutil.copytree(base/folder,lab/folder,dirs_exist_ok=True,ignore=shutil.ignore_patterns('__pycache__'))
for f in ['pubspec.yaml','LICENSE','benchmarks/live/MainFlutterWindow.swift','benchmarks/live/scenes.frag','docs/assets/alpine_golden.jpg','docs/assets/tokyo_neon.jpg']:
 (lab/f).parent.mkdir(parents=True,exist_ok=True)
 shutil.copy(base/f,lab/f)
p=lab/'benchmarks/weave/run.py'
s=p.read_text().replace('Path.home() / "Library/Caches/HyperBlur/hb_weave_live"','ROOT / "hb_weave_live"').replace('["flutter", "pub", "get"]','["flutter", "pub", "get", "--offline"]')
p.write_text(s)
p=lab/'benchmarks/weave/main.dart'
s=p.read_text().replace('late final HyperBlurWeave weave, joined;','late final WideImageBlur sdkBlur;\nlate final HyperBlurWeave weave, joined;').replace("  } else if (method == 'clear') {","  } else if (method == 'sdk') {\n    sdkBlur.draw(c,src);\n  } else if (method == 'clear') {").replace('  weave = await HyperBlurWeave.load(sigma: sigma);','  sdkBlur = await WideImageBlur.load(sigma: sigma);\n  weave = await HyperBlurWeave.load(sigma: sigma);')
p.write_text(s)
