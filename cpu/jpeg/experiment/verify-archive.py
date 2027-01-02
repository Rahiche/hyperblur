from pathlib import Path
import csv, subprocess, sys, tempfile, shutil
for path in [Path('mac'),Path('linux')]:
 if not (path/'summary.csv').exists(): continue
 with tempfile.TemporaryDirectory() as d:
  for n in ['quality.csv','edges.csv','trials.csv']:shutil.copy2(path/n,d)
  subprocess.run([sys.executable,str(Path('summary.py').resolve())],cwd=d,check=True,stdout=subprocess.DEVNULL)
  for n in ['summary.csv','paired.csv']:assert (path/n).read_bytes()==(Path(d)/n).read_bytes(),n
  print(path,'verified totals, pairing, per-photo and quality summary from logged trials')
