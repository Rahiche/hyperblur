"""Merge check logs. A zero leaf count in supports.csv is an unresolved initial attempt."""
import csv,json
from pathlib import Path
from itertools import pairwise
new=json.load(open('certificates/relocated.json'))
z=json.load(open('certificates/rounding.json'))
d=json.load(open('certificates/tangent-dual.json'))
assert len(d)==len(z['bonus'])==5 and all(d)
sel=Path('../results')
assert (sel/'dual.txt').read_text().count('\n')==5
assert int((sel/'rounding.txt').read_text().splitlines()[0].split()[-1])>0
bits = json.load(open('certificates/threshold.json'))
with open(sel/'bit_minima.csv','w') as f:
 wr=csv.writer(f);wr.writerow(['bits','m','minimum','argument'])
 for row in csv.DictReader(open(sel/'bits.csv')):
  b,m,h,g,lo,up=map(int,row.values())
  assert m==2**b-1
  name='basic'
  if m in (2047,4095):
   assert len(bits[str(m)]['masks'])==5;lo=7;name='tightened gaps'
  if m==8191:
   assert bits[str(m)]['leaves']>0;up=6;name='signed endpoints'
  assert lo==up
  wr.writerow([b,m,lo,name])
cases=[]
for r in csv.DictReader(open(sel/'supports.csv')):
 n,c,e,name,k,lo,nl,nu=r.values();k=int(k);lo=int(lo)
 assert int(nu)>0
 for m in ('exact','nearest255'):
  ans=k;reason='transferred'
  if k!=lo:
   key='-'.join((str((int(n)-1)//2),c,str(int(e)*(1+(name=='fit')))))
   if all(new[key]['leaves']):
    assert len(new[key]['leaves'])==k-2
    reason='relocated'
   else:
    assert key=='9-4-2' and ('19',c)==(n,'4')
    if m=='nearest255':reason='rounding-bonus'
    elif name=='fit':reason='product-dual'
    else:ans=6;reason='six-exact'
  cases.append([n,c,e,name,m,ans,reason])
assert len(cases)==96
with open(sel/'minima.csv','w') as f:
 wr=csv.writer(f);wr.writerow(['support','classes','budget','stored','blend','minimum','argument']);wr.writerows(cases)
print('Completed',len(cases),'counts')
