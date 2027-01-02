"""The 19 x 19 phase-balanced exception. Requires relocate.py results."""
import check_counts as m
from itertools import pairwise
import json
from pathlib import Path
from math import ceil
c=m.c=4;r=m.radius=9;m.V=4096;m.E=510*(2*r+1)*m.Q;m.xx=range(-r,r+1)
assert sum(j*j for j in m.xx)<m.V
m.ref.cache_clear()
Q=m.Q;U=m.U
def cuts(widths):
 x=[v*v*Q//(1024*10**8)-Q//4 for v in widths]
 assert x[0]==m.start and x[-1]==m.end and all(a<b for a,b in pairwise(x))
 return x
def upper(knots,mix=0):
 # Exact K(u) knots at specified dyadic variances. No mix means exact interpolation.
 K=[];cor=0
 for u in knots:
  k,loss=m.bracket(u);K.append((u,k));cor=max(cor,loss)
 seg=list(pairwise(K))
 def test(a,b,k0,k1):
  budget=2*U-m.dist(k0,k1)-3*m.E-cor
  for (u,f),(w,g) in seg:
   if u>b or w<a:continue
   avail=budget-(0 if not mix else (m.dist(f,g)+2*mix-1)//(2*mix))
   for v in (max(a,u),min(b,w)):
    if 255*sum(abs((w-u)*t-(w-v)*x-(v-u)*y) for x,y,t in zip(f,g,k0))>avail*(w-u):return False
  return True
 return m.prove(test)
def rounded(a,b,den=255):
 _,v,f,line,mask=m.witness(a,b)
 rad=(m.end-m.start)//(2*den)+1
 assert a<v-rad<v+rad<b and (2*rad)*den>m.end-m.start
 # Every crossing segment has rounding plateaus no wider than this full interval.
 # One request gains >= |slope|*(b-a)/(2*den+1), with no ties required.
 gain=abs(line(a)-line(b))//(2*den+1)
 def test(l,u,k0,k1):
  outside=l<=a or u>=b;inside=not(l>v+rad or u<v-rad)
  if not (outside or inside):return True
  y=f(k0);drift=m.dist(k0,k1)+4*m.E
  if outside and (b-a)*(y-drift)<max(line(l),line(u)):return False
  if inside and (b-a)*(y+drift+2*U)>=min(line(l),line(u))+gain:return False
  return True
 n=m.prove(test)
 return [n,a,b,v,rad,line(a),line(b),gain,mask]
if __name__=='__main__':
 assert __debug__
 knots=cuts(json.load(open('certificates/relocated.json'))['9-4-2']['widths'])
 assert len(knots)==6
 print('Six unmodified levels, exact blend, two codes, upper leaves',upper(knots),flush=True)
 lowergrid=cuts([480000,580000,700000,850000,1040000])
 print('Forcing four interior knots, exact or nearest/255, two codes exact levels or one fitted', [m.lower(a,b,2) for a,b in pairwise(lowergrid)],flush=True)
 data=[rounded(a,b) for a,b in pairwise(knots)]
 print('Forcing five interior knots under nearest/255, two codes unmodified or one fitted', [(v[0],v[7]/(v[2]-v[1])/U) for v in data])
 Path('certificates/rounding.json').write_text(json.dumps(dict(knots=knots,lowergrid=lowergrid,bonus=data)))
