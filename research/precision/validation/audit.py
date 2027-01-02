"""Independent consistency checks on the bundled artifact. This does not replace the proof replay."""
import csv,json,sys,hashlib
from pathlib import Path
from collections import Counter
from fractions import Fraction as F
from statistics import median
from decimal import Decimal
base=Path(__file__).resolve().parents[1]
root=base/'results'
def rows(file):
 with open(file) as f:return list(csv.DictReader(f))
assert __debug__
def polynomial(t):
 return 41287680*t**5+8601600*t**4+5877760*t**3+376320*t*t+88704*t+1120
def J(a):return 6881280*a**6-8601600*a**5+5770240*a**4-2419200*a**3+635712*a**2-96096*a+6435
assert 34406400**2<4*206438400*8000000
assert 752640**2<4*9633280*88704
for i in range(7):
 x=F(i,8)
 assert J(x+F(1,4))-J(F(1,4))==41287680*x**6/6+8601600*x**5/5+5877760*x**4/4+376320*x**3/3+88704*x**2/2+1120*x
assert polynomial(F(236782839687,10**12)-F(1,4))<0<polynomial(F(236782839688,10**12)-F(1,4))
print('Integrated error polynomial, positivity and rational minimizer bracket verified')
t=rows(root/'minima.csv')
assert len(t)==len({tuple(v.values())[:5] for v in t})==96
for v in t:
 s,c,e,k,b,n,src=v.values()
 expected={'fit':[7,5,4],'exact':[9,7,5]}[k][['1','2','4'].index(e)]
 if (s,c,e,k,b)==('19','4','2','exact','exact'):expected=6
 assert int(n)==expected
bi=rows(root/'bit_minima.csv')
assert list(map(lambda z:int(z['bits']),bi))==list(range(8,18))
assert all(int(z['minimum'])==6+int(int(z['bits'])<13) for z in bi)
C=base/'continuous/certificates'
du=json.load(open(C/'tangent-dual.json'))
assert [len(a) for a in du]==[18,32,29,28,14]
assert max(F(z['n'],z['d']) for v in du for z in v)<F(98677,100000)
print('All 96 minima, bit table and 121 dual cells consistent')
reader=rows(root/'timing.csv');dates={}
for host in ['intel','amd','arm']:
 raw=[r for p in sorted((root/host).glob('run*.csv')) for r in rows(p)]
 assert len(raw)==5500
 cases={}
 for r in raw:
  key=(int(r['photo']),F(r['sigma']),r['method'])
  assert key not in cases
  cases[key]=r
  r['time']=median(F(r[f't{i}_us']) for i in range(1,4))/1000
 dates[host]=cases
 for r in reader:
  if r['host']!=host:continue
  s=F(r['sigma']);m=r['method']
  a=[cases[i,s,m]['time'] for i in range(801,901)]
  v=[cases[i,s,'precise']['time'] for i in range(801,901)]
  assert abs(float(median(a))-float(r['median_ms']))<1e-9
  assert abs(float(median(p/q for p,q in zip(a,v)))-float(r['ratio_over_precise']))<1e-9
  if m=='ij':assert all(t>u for t,u in zip(a,v))
 for k,n,bd in [('plain',17874,0),('precise',15144,0),('skip',15190,46),('ij',17862107,64680),('tight',757699,2858),('schmid',19131,80)]:
  rs=[r for r in raw if r['method']==k]
  assert sum(int(t['miss']) for t in rs)==n and sum(int(t['edge_miss']) for t in rs)==bd
  for r in rs:
   if k in ('ij','tight'):
    a=cases[int(r['photo']),F(r['sigma']),'precise']
    assert all(Decimal(a[c])<=Decimal(r[c]) for c in ('edge','peak','p99')) and Decimal(a['psnr'])>=Decimal(r['psnr'])
 print(host,'5500 records, independent latency, paired ratios and accuracy checks passed')
for k,r in dates['intel'].items():
 for h in ('amd','arm'):
  assert dates[h][k]['in_hash']==r['in_hash']
  if k[2]!='fft32':assert dates[h][k]['out_hash']==r['out_hash']
rs=rows(root/'dense.csv')
assert len(rs)==len({(z['photo'],z['sigma'],z['method']) for z in rs})==1500
assert all(z['hash_equal']=='1' and z['miss']==z['cloud_miss']==dates['intel'][int(z['photo']),F(z['sigma']),z['method']]['miss'] for z in rs)
assert sum(int(z['near_ties']) for z in rs if z['method']=='precise')==4
print('Cross-host and dense evaluation checks passed')
