"""Aggregate repeated timings, spatial errors and motion scores in the benchmark."""
import csv
import json
from pathlib import Path
from statistics import mean, median

DATA = Path(__file__).resolve().parent/'results/phase'


def group(file):
    rows = {}
    with (DATA/file).open() as f:
        for row in csv.DictReader(f):
            rows.setdefault(row['method'], []).append(row)
    return rows


def timings(stem, n=3):
    runs = [group(f'{stem}-{i}.csv') for i in range(1,n+1)]
    for method in runs[0]:
        for stage in ('field','full'):
            times = [[float(r['ms']) for r in run[method] if r['pass']==stage] for run in runs]
            if not times[0]:
                continue
            assert all(len(samples)==60 and min(samples)>0 for samples in times)
            print(method,stage,*[round(median(s),4) for s in times], 'median',
                  round(median(map(median,times)),4),'p95',round(median(sorted(s)[56] for s in times),4))


def quality():
    print('method synthetic_dB Tokyo_dB alpine_dB peak_255 RMS_vs_joint peak_vs_joint')
    for method, rows in group('quality.csv').items():
        assert [int(r['frame']) for r in rows] == list(range(6))
        ps = [float(r['psnr']) for r in rows]
        peak = max(float(r['max_error_255']) for r in rows)
        rms = mean(float(r['rms_vs_joint_255']) for r in rows)
        worst = max(float(r['peak_vs_joint_255']) for r in rows)
        if method == 'joint_fit':
            assert min(ps)>=40 and peak<=8 and worst<1.001
        print(method,*[round(v,4) for v in (mean(ps[:4]),*ps[4:],peak,rms,worst)])


def motion():
    print('method stepRMS[UI,Tokyo,Alpine] peak curvature combMaxDev meanRanges[diagonal,slant,check,oldMask,newMask,reverseMask]')
    for method, rows in group('motion.csv').items():
        scenes = [[r for r in rows if int(r['scene'])==s] for s in range(11)]
        assert all([int(r['frame']) for r in scene] == list(range(32)) for scene in scenes)
        def rms(rows,key):
            return round(mean(float(r[key])**2 for r in rows)**0.5,4)
        natural=sum(scenes[:3],[])
        if method == 'joint_fit':
            assert all(abs(float(r[k])-255/32)<=2 for r in sum(scenes[3:5],[])
                       for k in ('min_red','max_red'))
            assert [int(float(s[0]['mean_red'])) for s in scenes[8:]] == [16,255,16]
        print(method,*[rms(scene[1:],'step_rms') for scene in scenes[:3]],
              int(max(float(r['step_max']) for r in natural)),rms(natural,'curvature_rms'),
              round(max(abs(float(r[key])-255/32) for r in sum(scenes[3:5],[]) for key in ('min_red','max_red')),3),
              *['%.1f-%.1f'%(min(v),max(v)) for v in
                [[float(r['mean_red']) for r in scene] for scene in scenes[5:]]])


def flutter():
    rows = list(map(json.loads,(DATA/'flutter_m3.jsonl').read_text().splitlines()))
    assert len(rows)==36
    print('Flutter raster medians, microseconds')
    for mode in sorted({r['mode'] for r in rows}):
        for cards in (1,16):
            times = [r['rasterUs'] for r in rows if r['mode']==mode and r['cards']==cards]
            assert len(times)==3 and all(len(t)==90 for t in times)
            print(mode,cards,*map(median,times),'median',median(map(median,times)))


if __name__=='__main__':
    timings('m3')
    quality()
    motion()
    flutter()
