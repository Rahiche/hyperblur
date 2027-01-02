"""Pool like configurations by adding elapsed presentation time within each block."""
import csv
import math
import statistics as st
import sys
from collections import defaultdict
from pathlib import Path

def pct(values, p):
    return sorted(values)[max(0, math.ceil(len(values)*p)-1)]

def main(paths):
    groups = defaultdict(list)
    blocks = defaultdict(list)
    for path in paths:
        with open(path) as file:
            for r in csv.DictReader(file):
                blocks[Path(path).name, int(r['block'])].append(r)
    records = []
    for (filename, block), rows in blocks.items():
        r = rows[0]
        key = (int(r['width']), int(r['levels']), r['method'])
        assert all((int(a['width']), int(a['levels']), a['method']) == key for a in rows)
        times = [float(a['presented_s']) for a in rows if float(a['presented_s'] or '0') > 0]
        assert len(times) > 1 and times == sorted(set(times))
        gaps = [1000*(b-a) for a,b in zip(times,times[1:])]
        gpu = [float(a['gpu_ms']) for a in rows if float(a['gpu_ms'] or '0')>0]
        assert gpu
        deficit = max(0, round(sum(gaps)*min(int(r['hz']),120)/1000)-len(gaps))
        fps = 1000*len(gaps)/sum(gaps)
        records.append([filename,block,*key,len(rows),len(times),len(gpu),f'{fps:.3f}',deficit,
                        f'{pct(gaps,.95):.3f}',f'{max(gaps):.3f}',f'{st.median(gpu):.3f}',f'{pct(gpu,.95):.3f}'])
        groups[key].append((gaps,gpu,len(rows),deficit,fps))
    with open(Path(paths[0]).with_suffix('.blocks.csv'),'w') as file:
        out=csv.writer(file)
        out.writerow('file block width levels method submissions stamps gpu_samples fps deficit gap95 max_gap gpu50 gpu95'.split())
        out.writerows(records)
    print('width,n,method,fps,shortfall,gap95,gapMax,gpu50,gpu95,submissions,unshown,gpuMissing,fpsByBlock')
    for key, parts in sorted(groups.items()):
        gaps = sum([b[0] for b in parts],[])
        gpu = sum([b[1] for b in parts],[])
        count = sum(b[2] for b in parts)
        print(*key,f'{1000*len(gaps)/sum(gaps):.2f}',sum(b[3] for b in parts),
              *[f'{x:.3f}' for x in [pct(gaps,.95),max(gaps),st.median(gpu),pct(gpu,.95)]],
              count,count-len(gaps)-len(parts),count-len(gpu),
              ' '.join(f'{b[-1]:.2f}' for b in parts),sep=',')
if __name__=='__main__':
    main(sys.argv[1:])
