"""Aggregate stored trials. One file per VM worker, one fixed photo cluster per block."""
import csv,hashlib,os,sys
from pathlib import Path
import numpy as np
root=Path(__file__).resolve().parent.parent
d=root/'results'
methods='precise plain skip default spline vyv deriche fft32 ij tight schmid'.split()
ss=[16.,31.75,48.,64.,96.]
rng=np.random.default_rng(20270101)
boot=rng.integers(0,100,(5000,100))
def q(a):return np.quantile(a,[.5,.95])
def interval(a):
 t=np.median(a[boot],axis=1);return np.quantile(t,[.025,.975])
def check(rows,m):
 return np.array([[float(rows[i,s,m][k]) for k in ('psnr','p99','edge','peak')] for s in ss for i in range(801,901)])*np.array([1,-1,-1,-1])
cross={}
with open(d/'timing.csv','w') as fp,open(d/'accuracy.csv','w') as fa,open(d/'per-photo.csv','w') as fz:
 w=csv.writer(fp);w.writerow('host,sigma,method,median_ms,p95_ms,ratio_over_precise,low,high,precise_faster,psnr,p99,edge,peak,miss,edge_miss'.split(','))
 qa=csv.writer(fa);qa.writerow('host,method,miss,edge_miss,peak,median_psnr,median_edge,beats_IJ,beats_tight,precise_wins_all_metrics,fewer_misses_than_precise,more_misses_than_precise,matching_byte_outputs'.split(','))
 z=csv.writer(fz);z.writerow('host,method,median_overall,low,high,miss_delta_mean_per_crop,delta_lower,delta_upper'.split(','))
 for host in ('amd','intel','arm'):
  base=d/host
  if not (base/'host.txt').exists():continue
  for line in (base/'host.txt').read_text().splitlines():
   if '  ' in line and len(line.split('  ')[0])==64:
    sha,file=line.split('  ')
    if 'deps/' not in file:assert hashlib.sha256((root/file).read_bytes()).hexdigest()==sha,(host,file)
  rows={}
  for f in sorted(base.glob('run*.csv')):
   for r in csv.DictReader(open(f)):
    k=int(r['photo']),float(r['sigma']),r['method']
    assert k not in rows
    rows[k]=r
    cross.setdefault(k,[]).append((r['in_hash'],r['out_hash']))
    r['t']=np.median([float(r[f't{j}_us'])/1000 for j in (1,2,3)])
    assert r['t']>0
  assert len(rows)==5500
  print(host,len(rows),'max oracle difference',max(float(r['oracle_gap']) for r in rows.values()))
  assert all(len(set(rows[i,s,m]['in_hash'] for s in ss for m in methods))==1 for i in range(801,901))
  def col(m,key):return np.array([float(rows[i,s,m][key]) for s in ss for i in range(801,901)])
  me=check(rows,'precise');j0=check(rows,'ij');j1=check(rows,'tight')
  for m in methods:
   val=check(rows,m)
   diff=col(m,'miss')-col('precise','miss')
   count=sum(rows[i,s,'precise']['out_hash']==rows[i,s,m]['out_hash'] for i in range(801,901) for s in ss)
   beats=lambda a,b:np.all(a>=b,axis=1).sum()
   qa.writerow([host,m,int(col(m,'miss').sum()),int(col(m,'edge_miss').sum()),col(m,'peak').max(),np.median(col(m,'psnr')),np.median(col(m,'edge')),beats(val,j0),beats(val,j1),beats(me,val),(diff<0).sum(),(diff>0).sum(),count])
   time=np.median((col(m,'t')/col('precise','t')).reshape(5,100),axis=0)
   delta=diff.reshape(5,100).sum(axis=0)
   z.writerow([host,m,np.median(time),*interval(time),delta.mean(),*np.quantile(delta[boot].mean(axis=1),[.025,.975])])
   for j,s in enumerate(ss):
    c=lambda k:col(m,k).reshape(5,100)[j]
    t=c('t');ratio=t/col('precise','t').reshape(5,100)[j]
    w.writerow([host,s,m,*q(t),np.median(ratio),*interval(ratio),(ratio>1).sum(),np.median(c('psnr')),np.median(c('p99')),np.median(c('edge')),c('peak').max(),int(c('miss').sum()),int(c('edge_miss').sum())])
  assert len([k for k in rows if rows[k]['method']=='precise'])==500
with open(d/'reproducibility.csv','w') as f:
 wr=csv.writer(f);wr.writerow(['method','equal_output_hashes','total'])
 for m in methods:
  v=[p for (i,s,n),p in cross.items() if n==m]
  assert all(len(set(x for x,_ in p))==1 for p in v)
  wr.writerow([m,sum(len(set(y for _,y in p))==1 for p in v),len(v)])
