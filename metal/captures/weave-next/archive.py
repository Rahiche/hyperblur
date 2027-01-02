from pathlib import Path
import gzip
dest=Path("benchmarks/results/weave/live")
for f in Path('build/weave').glob('runH-*'):
    name=f.name.replace('runH-','').replace('q-', 'quality-').replace('q48','sigma48')
    src=f/('scores.json' if name.startswith(('quality','sigma48')) else 'data.json')
    if src.exists():
        (dest/(name+'.json.gz')).write_bytes(gzip.compress(src.read_bytes(),mtime=0))
