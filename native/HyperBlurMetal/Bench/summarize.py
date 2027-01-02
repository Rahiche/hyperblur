"""Recalculate the variable-blur comparisons using Python 3.10+ standard library."""
from pathlib import Path
import csv, statistics as st, math, sys
from collections import defaultdict,Counter

root = Path(__file__).resolve().parent/'Results'
def load(name,table):
    with (root/f'{name}-{table}.csv').open() as f:
        return list(csv.DictReader(f))

def save(name,columns,rows):
    with (root/name).open('w',newline='') as f:
        w=csv.writer(f)
        w.writerow(columns.split())
        for row in rows:
            w.writerow([round(x,6) if isinstance(x,float) else x for x in row])

def p95(a):
    return sorted(a)[math.ceil(.95*len(a))-1]

def results(paths):
    speeds=[]; matched=[]; scores=[]; comparisons=[]
    for run in paths:
        times = load(run,'times')
        quality = load(run,'quality')
        print(run,Counter(r['device'] for r in times),Counter(r['thermal'] for r in times))
        expected = {'survey':120,'confirm':240}.get(run)
        groups=defaultdict(lambda:defaultdict(list))
        for r in times:
            groups[(int(r['width']),int(r['levels']),r['mask'])][r['method']].append(r)
        assert len(groups)==4
        for case,methods in groups.items():
            gpu={}
            for m,rows in methods.items():
                assert not expected or len(rows)==expected
                assert [int(r['round']) for r in rows]==list(range(len(rows)))
                assert len(set(Counter(r['slot'] for r in rows).values()))==1
                g=[float(r['gpu_ms']) for r in rows]
                wall=[float(r['wall_ms']) for r in rows]
                assert min(g)>0 and all(math.isfinite(v) for v in g+wall)
                gpu[m]=g
                speeds.append([run,*case,m,len(g),st.median(g),p95(g),st.median(wall),p95(wall)])
            h,a=gpu['HyperBlur'],gpu['MPS pyramid']
            assert len(h)==len(a)
            def saving(b,c):return (1-st.median(b)/st.median(c))*100
            blocks=[saving(h[i:i+20],a[i:i+20]) for i in range(0,len(a),20)]
            matched.append([run,*case,len(h),st.median(h),st.median(a),saving(h,a),
                            p95(h),p95(a),sum(x<y for x,y in zip(h,a)),sum(b>0 for b in blocks),len(blocks)])
            print(case, 'HB %.4f MPS %.4f savings %.2f%% p95 %.4f / %.4f won %d/%d blocks' %
                  (st.median(h),st.median(a),saving(h,a),p95(h),p95(a),sum(b>0 for b in blocks),len(blocks)))
        q=defaultdict(lambda:defaultdict(dict))
        for r in quality:
            for mask in ['any',r['mask']]:
                for kind in ['all',r['kind']]:
                    for levels in ['both',r['levels']]:
                        key=(r['reference'],mask,kind,levels)
                        pair=r['levels'],r['pose']
                        assert pair not in q[key][r['method']]
                        q[key][r['method']][pair]=r
        for key,methods in q.items():
            avg={}
            for method,records in methods.items():
                rows=list(records.values())
                weights=[int(r['channels']) for r in rows]
                def mean(col,power=1):
                    return (sum(float(r[col])**power*k for r,k in zip(rows,weights))/sum(weights))**(1/power)
                avg[method]=mean('mae')
                scores.append([run,*key,method,len(rows),sum(weights),avg[method],mean('rmse',2),
                               max(float(r['peak']) for r in rows),sum(int(r['over2']) for r in rows)/sum(weights)])
            h,a=methods['HyperBlur'],methods['MPS pyramid']
            assert h.keys()==a.keys()
            b,c=avg['HyperBlur'],avg['MPS pyramid']
            wins=sum(float(h[p]['mae'])<float(a[p]['mae']) for p in h)
            comparisons.append([run,*key,len(h),b,c,100*(1-b/c),wins])
            if key[1]=='any' and key[3]=='both':
                print(key[0],key[2], '%.4f vs %.4f, %.1f%% less MAE, wins %d/%d'%(b,c,100*(1-b/c),wins,len(h)))
                if key[2]=='all' and expected: assert len(h)==20
    save('speed.csv','run width levels mask method n median_gpu_ms p95_gpu_ms median_wall_ms p95_wall_ms',speeds)
    save('paired.csv','run width levels mask pairs hyper_ms apple_ms saved_percent hyper_p95 apple_p95 wins blocks_won blocks',matched)
    save('quality.csv','run reference mask kind levels method frame_cases channels mae rmse max_abs fraction_over_two',scores)
    save('agreement.csv','run reference mask kind levels frame_cases hyper_mae apple_mae mae_reduction_percent wins',comparisons)
if __name__=='__main__':results(sys.argv[1:] or ['survey','confirm'])

def markdown():
    doc=Path(__file__).resolve().parent/'README.md'
    text=doc.read_text()
    def rows(file):
        with (root/file).open() as data:
            return list(csv.DictReader(data))
    timing=rows("paired.csv")
    quality=rows("agreement.csv")
    lines=['Median GPU duration for the complete variable blur, in milliseconds. Positive savings favor HyperBlur. The final column counts the 20-frame blocks where HyperBlur had lower median GPU time.','',
           '| Run | Output | Levels | Mask | HyperBlur | MPS pyramid | Time saved | Blocks |',
           '|---|---|---:|---|---:|---:|---:|---:|']
    for r in timing:
        w='4K' if r['width']=='3840' else '1080p'
        lines.append(f"| {r['run']} | {w} | {r['levels']} | {r['mask']} | {float(r['hyper_ms']):.3f} | {float(r['apple_ms']):.3f} | {float(r['saved_percent']):.1f}% | {r['blocks_won']}/{r['blocks']} |")
    lines.extend(['','Mean absolute RGB error at 4K, measured in code values from 0 to 255. Both masks and level counts are included. Each win means lower mean error for one pose and level count.','',
                  '| Run | Reference | Content | HyperBlur | MPS pyramid | HyperBlur wins |',
                  '|---|---|---|---:|---:|---:|'])
    for r in quality:
        if r['mask']!='any' or r['levels']!='both':continue
        ref='Direct Gaussian' if r['reference']=='gaussian' else 'Full MPS'
        lines.append(f"| {r['run']} | {ref} | {r['kind']} | {float(r['hyper_mae']):.4f} | {float(r['apple_mae']):.4f} | {r['wins']}/{r['frame_cases']} |")
    left,right='<!-- begin measurements -->','<!-- end measurements -->'
    doc.write_text(text.split(left)[0]+left+'\n'+'\n'.join(lines)+'\n'+right+text.split(right)[1])

if __name__=='__main__' and not sys.argv[1:]: markdown()
