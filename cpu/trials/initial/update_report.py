from pathlib import Path
p=Path('report.py')
s=p.read_text()
s=s.replace("import csv","import csv\nimport gzip")
s=s.replace("    with (folder / (name + '.csv')).open() as f: yield from csv.DictReader(f)", """    path=folder / (name+'.csv')
    with (path.open() if path.exists() else gzip.open(str(path)+'.gz','rt')) as f:
        yield from csv.DictReader(f)""")
s=s.replace('def metric(r,m):\n    return float(r[m])\n','')
s=s.replace('if k[1]%8==0:',"if k[1]%8==0 and 'stream' in table:")
s=s.replace("for m in ['thin','bare','dual']+","for m in ['thin','bare']+(['dual'] if group!='berkeley' else [])+")
s=s.replace("if group=='kodak':\n        for s in S:\n            print(s,'misses guard precise dual',*[sum(int(t[m]['miss']) for k,t in q.items() if k[3]==s) for m in ('guard','precise','dual')])","""if group in ('kodak','berkeley'):
        for s in S:
            z=[t for k,t in q.items() if k[-1]==s]
            print(s,'misses guard precise guard3',*[sum(int(t[m]['miss']) for t in z) for m in ('guard','precise','guard3')],'guard and guard3 with_peak vs precise',*[sum(compare(t[m],t['precise'])[1] for t in z) for m in ('guard','guard3')])
    for m in ('guard','guard3'):
        bad=[tab for tab in q.values() if not compare(tab[m],tab['precise'])[1]]
        if bad:
            print('worst losses for',m,'(dB p99 edge peak)',*[max(0,max((float(tab[m][j])-float(tab['precise'][j]))*sign for tab in bad)) for j,sign in zip(('psnr','p99','edge','peak'),(-1,1,1,1))])""")
s=s.replace("if name.endswith('compact') and not boundary:", "if (name.endswith('compact') or name.startswith('berkeley')) and not boundary:")
s=s.replace('def latency(t,group,methods):','def latency(t,group,methods,target="guard"):').replace("'ratios precise thin bare / guard, wins vs precise thin bare'", "'ratios precise thin bare /',target,'wins vs precise thin bare'").replace("a[m]/a['guard']","a[m]/a[target]")
s=s.replace("def paired(t):","def paired(t,n=24):").replace('len(keys)==24','len(keys)==n').replace('integers(0,24,(4000,24))','integers(0,n,(4000,n))')
s=s.replace("def step_checks():","def step_checks(tag=''):").replace("rows('quality_steps')","rows('quality_steps'+tag)").replace("rows('envelope')","rows('envelope'+tag)")
s=s.replace("    step_checks()\n","""    step_checks()
    deeper()
    step_checks('_deep')
    q=scores('berkeley')
    quality('berkeley',q)
    assert len(q)==1000
    for name in ['berkeley_4907','berkeley_52923']:
        t=timings(name,q,7)
        print(name,'DEEP build, ms, median of case medians')
        latency(t,by['kodak'],configs('berkeley'))
        paired(t,200)
""")
marker='def report():'
s=s.replace(marker,'''def deeper():
    base={}
    label={}
    for g in ('kodak','extra','rotate','stress'):
        for k,table in scores(g).items():
            assert k not in base
            base[k]=table
            label[k]=g
    q=defaultdict(dict)
    for r in rows('quality_deep'):
        k,m=key(r),r['method']
        assert m not in q[k]
        if m in base[k]:
            assert r['digest']==base[k][m]['digest']
            assert all(float(r[i])==float(base[k][m][i]) for i in ('miss','peak','psnr','p99','edge'))
        q[k][m]=r
    assert set(q)=={k for k in base if k[-1]>=64}
    methods=('precise','thin','bare','guard','deepDual','deep','deep3')
    assert all(set(t)==set(methods) for t in q.values())
    print('\\nStride 16 challenge at sigma >=64')
    for group in ('kodak','extra','rotate','stress'):
        z={k:v for k,v in q.items() if label[k]==group}
        print(group,len(z),'cases')
        for m in methods:
            bad=[k for k,t in z.items() if not compare(t[m],t['precise'])[1]]
            print(m,'misses, max peak, with_peak vs Precise',sum(int(t[m]['miss']) for t in z.values()),max(float(t[m]['peak']) for t in z.values()),len(z)-len(bad))
            if m in ('deep','deep3') and bad:print('failed cases',bad)
    for name in ('deep_3565','deep_8123'):
        t=timings(name,q,7)
        print(name,'median ms by size. Kodak orientations pooled. Excludes stress.')
        latency({k:a for k,a in t.items() if label[k]!='stress'},lambda k:(max(k[1:3]),k[3]),methods,'deep')
    all_rot={k:v.copy() for k,v in base.items() if label[k]=='rotate'}
    for k,v in all_rot.items():
        if k[-1]>=64:
            for m,m2 in [('guard','deep'),('guard3','deep3'),('dual','deepDual')]:v[m]=q[k][m2]
    for b in ('reuse','once'):
        t=timings('rotating_deep',all_rot,3,b)
        print('rotating_deep',b,'DEEP build, ms')
        latency(t,lambda k:(k[1],k[3]),CORE)

'''+marker)
p.write_text(s)
p=Path('deep.py')
s=p.read_text().replace("            ref=oracle(x[:,:,:3],s)", "            ref=oracle(x[:,:,:3],s)\n            opaque=bool(np.all(x[:,:,3]==255))").replace("                    z.writerow(base+metrics", "                    if opaque: assert np.all(y[:,:,3]==255)\n                    z.writerow(base+metrics")
p.write_text(s)
