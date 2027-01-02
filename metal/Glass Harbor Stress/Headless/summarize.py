"""Validate all matched inputs and write complete GPU timing statistics."""
from collections import Counter, defaultdict
from pathlib import Path
import csv
import math
import statistics

ROOT = Path(__file__).resolve().parent
RUNS = {
    'initial': (4,5,[1,4,6,8,10,12,14,16,18]),
    'confirmA': (12,8,[5,10,9,11,6]),
    'confirmB': (12,8,[10,5]),
    'strong': (8,8,[5,10,9]),
    'uhd': (6,6,[1,2,3]),
}

def by_run(name):
    rounds, steps, loads = RUNS[name]
    with (ROOT / (name + '.csv')).open() as raw:
        rows = list(csv.DictReader(raw))
    assert len(rows) == 2 * steps * rounds * len(loads)
    times = defaultdict(dict)
    for r in rows:
        n, rnd, order, step = (int(r[k]) for k in ('layers','round','order','step'))
        assert n in loads and rnd in range(rounds) and step in range(steps)
        assert int(r['height']) == (2160 if name == 'uhd' else 1080)
        assert int(r['width']) == (3840 if name == 'uhd' else 1920)
        assert float(r['strength']) == (64 if name == 'strong' else 32)
        assert r['method'] == ('MPS' if (rnd+order)%2==0 else 'HyperBlur')
        assert abs(float(r['scene_t']) - (2 + (rnd*steps+step)/120)) < 1e-9
        assert float(r['gpu_ms'])>0
        methods = times[(n,rnd,step)]
        assert r['method'] not in methods
        methods[r['method']] = float(r['gpu_ms'])
    assert all(set(v)=={'HyperBlur','MPS'} for v in times.values())
    print(name,len(times),'matched pairs verified')
    return rows

def describe(name,rows,out):
    for count in sorted(set(int(r['layers']) for r in rows)):
        sample = [r for r in rows if int(r['layers'])==count]
        for method in ('HyperBlur','MPS'):
            sub = [r for r in sample if r['method']==method]
            values = sorted(float(r['gpu_ms']) for r in sub)
            n = len(values)
            median = statistics.median(values)
            elapsed = [float(r['wall_ms']) for r in sub]
            entry = [name,sub[0]['width'],sub[0]['height'],sub[0]['strength'],count,method,n,
                     round(median,5),round(values[math.ceil(n*.95)-1],5),round(values[-1],5),
                     sum(v>1000/60 for v in values),sum(v>1000/120 for v in values),
                     round(statistics.median(elapsed),5)]
            out.writerow(entry)

with (ROOT/'Summary.csv').open('w',newline='') as f:
    writer = csv.writer(f)
    writer.writerow(['run','source_width','source_height','strength','layers','method','samples',
                     'gpu_median_ms','gpu_p95_ms','gpu_max_ms','gpu_over_60hz_count',
                     'gpu_over_120hz_count','serial_wall_median_ms'])
    all_rows = {name:by_run(name) for name in RUNS}
    for name,rows in all_rows.items():
        describe(name,rows,writer)
    describe('confirm pooled',[r for k in ('confirmA','confirmB') for r in all_rows[k] if int(r['layers']) in (5,10)], writer)
