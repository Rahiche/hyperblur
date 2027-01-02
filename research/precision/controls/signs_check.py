from direct_interval import Family,Q,U
import csv,sys
from fractions import Fraction as F
from decimal import Decimal, getcontext
getcontext().prec=40
C=Family(11,4)
W=[F(x)**2/1024-F(1,4) for x in ("48","62.1115","80.3716","104")]
Z=2**14
logs=[(Decimal(v.numerator)/Decimal(v.denominator)).ln() for v in W]
with open('signed_control.csv') as f:
 t=[list(map(int,row)) for row in list(csv.reader(f))[1:]]
assert len(t)==768
def bracket(v):
 x=1<<43;y=x*2
 while y-x>1:
  mid=(x+y)//2
  if C.raw(mid,44)[2]<v*Q:x=mid
  else:y=mid
 a=C.raw(x-1,44);b=C.raw(y+1,44)
 assert a[2]+sum(C.T)<v*Q<b[2]
 return C.bounds(a,b)
K=[bracket(v) for v in W]
rows=[]
for h,(i,j,*a) in enumerate(t):
 assert (i,j)==divmod(h,256) and len(a)==4 and sum(a)==Z and all(-32768<=x<32768 for x in a)
 vv=W[i]+(W[i+1]-W[i])*F(j,255);u=(Decimal(vv.numerator)/Decimal(vv.denominator)).ln()
 pred=[]
 for l in logs:
  q=Decimal(Z)
  for z in logs:
   if z!=l:q*=(u-z)/(l-z)
  pred.append(round(q))
 pred[max(range(4),key=lambda k:abs(pred[k]))]+=Z-sum(pred)
 assert pred==a
 lower=[0]*len(K[0][0]);upper=lower[:]
 for s,(low,high) in zip(a,K):
  for k,(x,y) in enumerate(zip(low,high)):
   lower[k]+=min(s*x,s*y);upper[k]+=max(s*x,s*y)
 rows.append((lower,upper))
count=[0]*len(t);peak=0
def visit(u,v,l,r):
 global peak
 L,H=C.bounds(l,r);z=0;hits=[]
 for i in range(3):
  a=W[i]*Q;b=W[i+1]*Q
  if u>b or v<a:continue
  j0=max(0,-((255*(a-u)/(b-a)+F(1,2))//1))
  j1=min(255,(255*(v-a)/(b-a)+F(1,2))//1)
  assert j0<=j1
  for j in range(j0,j1+1):
   k=i*256+j
   X,Y=rows[k]
   val=sum(max(y-Z*p,Z*q-x) for x,y,p,q in zip(X,Y,L,H))
   z=max(z,val);hits.append(k)
   if 5*val>8*Z*U:return False
 assert hits
 for k in hits:count[k]+=1
 peak=max(peak,z)
 return True
n=C.cover(visit)
assert min(count)>0
print('Verified',len(t),'signed rows, 40 decimal places for Lagrange evaluation. Full independent integer coverage in',n,'leaves. Max enclosure',peak/(Z*U),'L1',max(sum(abs(x) for x in a[2:]) for a in t)/Z)
