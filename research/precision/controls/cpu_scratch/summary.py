from pathlib import Path
import csv,numpy as np
rows=list(csv.DictReader(open('cases.csv')))
n=len(rows)//30
R={(int(r['id']),float(r['sigma']),r['method']):r for r in rows}
sigs=[16.,31.75,48.,64.,96.]
B=np.random.default_rng(20270101).integers(0,n,(5000,n))
def val(m,k):
 return np.asarray([[float(R[i,s,m][k]) for s in sigs] for i in range(801,801+n)])
p=val('precise','nmiss')
a=val('precise','peak')
print(n,'photos with 5 widths. Near ties',val('precise','near').sum())
for m in ['precise','plain','skip','star','small','pack']:
 v=val(m,'nmiss')
 d=val(m,'mismatch_vs_quarter')
 h=val(m,'peak')
 print(m,'miss total',int(v.sum()),'edge total',int(val(m,'edge').sum()),'peak',h.max(),'mismatch vs Precise',int(d.sum()), 'cases differing',int((d!=0).sum()),'miss per width', v.sum(axis=0))
 print('  cases improved tied worsened',sum((v<p).ravel()),sum((v==p).ravel()),sum((v>p).ravel()),'peak improved tied worsened', sum((h<a).ravel()),sum((h==a).ravel()),sum((h>a).ravel()))
 print('  percent improvement versus quarter, CI',100*(1-v.sum()/p.sum()), 100*np.percentile(1-v.sum(axis=1)[B].sum(axis=1)/p.sum(axis=1)[B].sum(axis=1), [2.5,97.5]))
 if m in ['precise','plain','skip']:
  src=[r for r in csv.DictReader(open('Evidence/results/dense.csv')) if r['method']==m and int(r['photo'])<801+n]
  print('  dense discrepancy',max(abs(float(r['peak'])-float(R[int(r['photo']),float(r['sigma']),m]['peak'])) for r in src))
