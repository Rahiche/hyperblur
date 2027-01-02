"""Recompute directly from the command and presentation logs with standard Python.
Usage: python3 audit.py '/path/to/Level Lab 120 - iPad'
"""
import sys, csv, statistics as st, random, math, collections, itertools
from pathlib import Path
med=st.median
root=Path(sys.argv[1])
R=root/'Research'
def read(p):
    with p.open() as f: return list(csv.DictReader(f))
def store(p,rows):
    with open(p,'w',newline='') as f:
        w=csv.DictWriter(f,fieldnames=rows[0].keys())
        w.writeheader()
        w.writerows(rows)
def pct(x,p=.95):
    return sorted(x)[math.ceil(len(x)*p)-1]
def groups(rows,*keys):
    d=collections.defaultdict(list)
    for r in rows: d[tuple(r[k] for k in keys)].append(r)
    return d
commands=[]
checks=[]
for folder in sorted((R/'Results').iterdir()):
    if not folder.is_dir(): continue
    name=folder.name
    case=next((tag for tag in ['matched','hold','half'] if name.startswith(tag)),'initial')
    data=read(folder/'timings.csv')
    assert all(float(r['end'])>float(r['start'])>0 and r['thermal']=='0' for r in data)
    assert all(float(r['start'])>=float(q['end']) for q,r in zip(data,data[1:]))
    assert (folder/'done.txt').read_text()=='complete'
    n=32 if case in ('hold','half') else 48
    for _,rows in groups(data,'grid','stage').items():
        assert len(rows)==8*n and len(groups(rows,'mode'))==8
        assert all(len(rows)==8 and len(groups(rows,'mode'))==8 for rows in groups(rows,'round').values())
        assert all(len(rows)==n//8 for rows in groups(rows,'slot','mode').values())
        assert len(groups(rows,'slot','mode'))==64
    for r in data:
        r.update(case=case,name=name,ms=1000*(float(r['end'])-float(r['start'])))
    commands.extend(data)
    for r in read(folder/'checks.csv'): checks.append(dict(r,case=case,width=data[0]['width']))
print('Timed commands',collections.Counter(r['case'] for r in commands))
print('RGB comparisons',len(checks),'unique (width,grid,pose,mode,reference,metrics)',len({tuple(v for k,v in r.items() if k!='case') for r in checks}))
print('Unique image/pose geometries',len(groups(checks,'width','grid','pose')))
for (m,ref),rows in groups(checks,'mode','reference').items():
    print(m,ref,'max',max(int(r['max']) for r in rows),'MAE',sum(int(r['total']) for r in rows)/sum(int(r['count']) for r in rows))
comparisons=[]
for (case,width,grid,stage),rows in sorted(groups(commands,'case','width','grid','stage').items()):
    lut={(r['name'],int(r['round']),r['mode']):r['ms'] for r in rows}
    names=sorted(set(r['name'] for r in rows))
    assert len(names)==2
    n=len(rows)//16
    modes={'initial':[('six12invalid','six13'),('seven12','seven13')],
           'half':[('six'+s,'four'+s) for s in ['32','16','Centered','Sampler']],
           'matched':[('sixShared','fourShared'),('six13','fourShared'),('six13','sixShared'),('four','fourShared'),('seven12','sevenShared'),('four','fourTile'),('six13','sixTile')],
           'hold':[('sixShared','fourShared')]}[case]
    for m,z in modes:
        a,b=[[lut[s,t,q] for s in names for t in range(n)] for q in [m,z]]
        d=[x-y for x,y in zip(a,b)]
        rec=dict(case=case,width=int(width),grid=int(grid),stage=stage,baseline=m,other=z,N=len(d),baseline_median=med(a),other_median=med(b),baseline_p95=pct(a),other_p95=pct(b),saved_pct=100*(1-med(b)/med(a)),paired=med(d),forward=med(d[:n]),reverse=med(d[n:]),wins=sum(x>0 for x in d),mean=st.mean(d),min=min(d),max=max(d))
        comparisons.append(rec)
        if m=='sixShared' and stage=='full':
            print(case,width,grid,'medians,p95,paired,fwd,rev,mean,wins',*(round(rec[k],5) for k in 'baseline_median other_median baseline_p95 other_p95 paired forward reverse mean wins'.split()))
            if width=='1920' and grid=='1040':
                random.seed(214325)
                boot=[]
                for i in range(5000):
                    sample=[]
                    for offset in (0,n):
                        for j in range(n//8):
                            t=offset+8*random.randrange(n//8)
                            sample.extend(d[t:t+8])
                    boot.append(med(sample))
                print('95% same-session bootstrap',pct(boot,.025),pct(boot,.975))
                print('stack, scratch, lut allocations',sorted(set((r['mode'],r['stackBytes'],r['scratchBytes'],r['lutBytes']) for r in rows if r['mode'] in (m,z))))
store('comparisons.csv',comparisons)
print('Maximum absolute bit-depth change (%)',max(abs(v['saved_pct']) for v in comparisons if v['stage']=='full' and v['case']=='initial'))
def shared(run):
    return [v for v in comparisons if v['stage']=='full' and v['case']==run and v['baseline']=='sixShared']
train=[v for v in shared('matched') if v['width']==1920]
def fit(train):
    xs=[(v['grid']/1920)**2 for v in train]
    ys=[v['paired'] for v in train]
    x0,y0=st.mean(xs),st.mean(ys)
    m=sum((x-x0)*(y-y0) for x,y in zip(xs,ys))/sum((x-x0)**2 for x in xs)
    b=y0-m*x0
    return m,b,math.sqrt(-b/m)
m,b,c=fit(train)
print('fit, threshold',m,b,c)
tests=shared('hold')
for drop in train:
    print('Omit',drop['grid'],'threshold',fit([r for r in train if r!=drop])[2])
for r in tests:
    r['forecast']=m*(r['grid']/1920)**2+b*(r['width']/1920)**2
    r['residual']=r['paired']-r['forecast']
    r['difference_of_medians']=r['baseline_median']-r['other_median']
    r['difference_of_p95s']=r['baseline_p95']-r['other_p95']
store('validation.csv',tests)
print('Prediction MAE, max',st.mean(abs(r['residual']) for r in tests),max(abs(r['residual']) for r in tests))
def regret(rows,threshold,score):
    costs=[abs(v[score]) if (v['grid']/v['width']>threshold)!=(v[score]>0) else 0 for v in rows]
    return (sum(x==0 for x in costs),st.mean(costs),max(costs))
for s in ['paired','difference_of_medians','mean','difference_of_p95s','forward','reverse']:
    print(s,'correct, mean regret, max',regret(tests,c,s))
for threshold in (0,.28,.282,.285,.30,1):
    print('sensitivity',threshold,regret(tests,threshold,'paired'))
for style in ('32','16','Centered','Sampler'):
    print('FP32 rule transfer',style,regret([r for r in comparisons if r['case']=='half' and r['stage']=='full' and r['baseline']=='six'+style],c,'paired'))
live=[]
for folder in sorted((root/'Live'/'Pad').iterdir()):
    if not folder.is_dir(): continue
    blockdata=read(folder/'blocks.csv')
    frames=read(folder/'frames.csv')
    for (grid,depth),rows in groups(frames,'gridW','levels').items():
        blocks=groups(rows,'block')
        sel=[r for r in blockdata if (r['block'],) in blocks]
        intervals=[]
        missed=0
        overlaps=0
        for block in blocks.values():
            for prev,r in zip(block,block[1:]):
                d=float(r['presented'])-float(prev['presented'])
                if d<=0: missed+=1
                else: intervals.append(d)
                overlaps+=float(r['gpuStart'])<float(prev['gpuEnd'])
        assert missed==0
        back=sum(int(r['backpressure']) for r in sel)
        callbacks=sum(int(r['callbacks']) for r in sel)
        assert callbacks==len(rows)+back+sum(int(r['noDrawable']) for r in sel)
        p=[1000*(float(r['presented'])-float(r['issued'])) for r in rows]
        g=[1000*(float(r['gpuEnd'])-float(r['gpuStart'])) for r in rows]
        r=dict(run=folder.name,width=rows[0]['width'],grid=grid,depth=depth,N=len(intervals),seconds=sum(intervals),fps=len(intervals)/sum(intervals),long=sum(d>1.25/120 for d in intervals),gap_p95_ms=1000*pct(intervals),gpu_median_ms=med(g),callback_to_present_ms=med(p),callback_to_present_p95_ms=pct(p),backpressure=back,callbacks=callbacks,overlaps=overlaps)
        live.append(r)
        if grid=='1360' or grid=='1040':
            print(folder.name,grid,depth,'fps gaps gpu callback->present backpressure callbacks overlap',*(round(r[k],3) for k in 'fps long gpu_median_ms callback_to_present_ms backpressure callbacks overlaps'.split()))
store('presentations.csv',live)
for depth in ['6','4']:
    big=[r for r in live if r['run'].startswith('big') and r['depth']==depth]
    print('4K pooled',depth,sum(r['N'] for r in big)/sum(r['seconds'] for r in big),'long',sum(r['long'] for r in big),'/',sum(r['N'] for r in big))
