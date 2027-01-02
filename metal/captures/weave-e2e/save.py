from pathlib import Path
import gzip,sys
out=Path('benchmarks/results/weave/reconstruction')
out.mkdir(parents=True,exist_ok=True)
for run in sys.argv[1:]:
 d=Path('build/weave')/run
 f=d/'scores.json'
 if not f.exists(): f=d/'data.json'
 (out/(run+'.json.gz')).write_bytes(gzip.compress(f.read_bytes(),mtime=0))
