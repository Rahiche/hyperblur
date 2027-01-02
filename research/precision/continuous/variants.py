"""Apply the same integer proof to several supports. Run from this folder."""
from pathlib import Path
from banks import FIT,GAUSSIAN_FIT,DEN
import math,csv,sys,json,itertools
def tables(n,kind,c,r):
 if kind=='fit':ss,bs=(FIT if c==4 else GAUSSIAN_FIT)[n]
 else:
  ss=[48*(104/48)**(j/(n-1)) for j in range(n)];ss[-1]=104;bs=[0]*n
 xs=range(-r,r+1)
 result=[]
 for s,b in zip(ss,bs):
  v=(s/32)**2-.25;l,h=-1.,3.
  for _ in range(60):
   a=(l+h)/2;p=[math.exp(-a*i*i/v-b*(i*i/v)**2) for i in range(r+1)]
   z=[sum(p[abs(i)] for i in xs if i%c==t) for t in range(c)]
   u=[w/(c*z[i%c]) for i,w in enumerate(p)]
   if 2*sum(i*i*w for i,w in enumerate(u))>v:l=a
   else:h=a
  k=[round(w*DEN) for w in u]
  if c==4:
   k[0]=DEN//4-2*sum(k[4::4]);k[2]=DEN//8-sum(k[6::4]);k[1]=DEN//4-sum(k[3::2])
  if s in (48,104):
   delta=round(v*DEN)-2*sum(i*i*w for i,w in enumerate(k))
   if c==4:
    assert delta%16==0
    k[3]+=delta//16;k[1]-=delta//16
   else:
    assert delta%2==0
    k[1]+=delta//2
  if c==1:k[0]=DEN-2*sum(k[1:])
  assert min(k)>=0
  result.append(k)
 return result
def check(r,c):
 import check_counts as m
 m.c=c;m.radius=r;m.V=4096;m.E=510*(2*r+1)*m.Q;m.xx=range(-r,r+1)
 assert sum(i*i for i in m.xx)<m.V
 m.ref.cache_clear()
 data={};seen=[]
 def get(n,kind,c):
  key=kind+str(n)
  if key not in data:data[key]=tables(n,kind,c,r)
  return data[key]
 m.bank=get
 for tol,raw in zip((1,2,4,8),m.gaps):
  cuts=[v*v*m.Q//(1024*10**8)-m.Q//4 for v in raw]
  assert m.start==cuts[0] and cuts[-1]<=m.end and all(a<b for a,b in itertools.pairwise(cuts))
  trials=[];witnesses=[]
  for a,b in itertools.pairwise(cuts):
   try:
    trials.append(m.lower(a,b,tol))
    _,v,f,line,mask=m.witness(a,b)
    witnesses.append([a,b,v,line(a),line(b),mask])
   except ArithmeticError:trials.append(0)
  data['witness'+str(tol)]=witnesses
  for fitted in (False,True):
   if (fitted and tol==1) or (not fitted and tol==8):continue
   eps=tol//(1+int(fitted));n=len(cuts)+1
   count=0
   try:count=m.upper(n,eps,fitted)
   except ArithmeticError:pass
   row=[2*r+1,c,eps,'fit' if fitted else 'exact',n,2+sum(t>0 for t in trials),sum(trials),count]
   print(','.join(map(str,row)),flush=True)
   seen.append(row)
 fn=Path('certificates');fn.mkdir(exist_ok=True);(fn/f'r{r}-c{c}.json').write_text(json.dumps(data,sort_keys=True))
 return seen
if __name__=='__main__':
 assert __debug__
 with open('../results/supports.csv','w') as f:
  w=csv.writer(f);w.writerow('support,classes,budget,type,attempted,minimum_lower,lower_leaves,upper_leaves'.split(','))
  for r,c in itertools.product((9,11,13,15),(1,4)):
   w.writerows(check(r,c));f.flush()
