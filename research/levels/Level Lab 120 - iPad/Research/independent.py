"""Check the four-coordinate error and obstruction by another route.
Use monotonicity of conditional expectations in variance, and a mesh plus exact
rational point estimates. This code imports no functions from the generator or
primary interval verifier. See the accompanying proof for the Lipschitz bound.
"""
from pathlib import Path
import itertools,csv,math
assert __debug__
P=Path(__file__).resolve().parent
def matrix(name):return [list(map(int,r)) for r in csv.reader((P/name).open())]
M=8192;U=1<<60;B=1<<22
def estimate(v):
 # v is a dyadic, passed as a float representing its exact value.
 L=0.1;H=1.0
 indices=list(range(-9,10));sq=[i*i for i in indices]
 for _ in range(46):
  r=(L+H)/2
  p=[r**k for k in sq]
  z=[4*sum(p[i::4]) for i in range(4)]
  val=sum(a*k/z[j%4] for j,(a,k) in enumerate(zip(p,sq)))
  if val<v:L=r
  else:H=r
 n,d=L.as_integer_ratio()
 # Re-evaluate at n/d with exact integers, then round down at U.
 h=[n**k*d**(81-k) for k in sq]
 z=[4*sum(h[i::4]) for i in range(4)]
 h=[a*U//z[j%4] for j,a in enumerate(h)]
 assert U-19<=sum(h)<=U and h==h[::-1]
 # True variance at n/d differs by <= 2^-34 from the requested one.
 assert abs(sum(a*k for a,k in zip(h,sq))-int(v*U))+19*81 < U>>34
 # Its folded product is within 38/U in L1 of this floor product.
 x=[h[9]]+[2*j for j in h[10:]]
 return [a*b for a in x for b in x]
# Total kernel estimate error <= 2^-35 + 38/U < 2^-34 in L1.
rows=matrix('bank.csv')
assert len(rows)==129 and all(len(w)==4 and sum(w)==B and sum(map(abs,w))<2*B for w in rows)
basis=[estimate(x) for x in (2.,3.25,5.5,10.3125)]
S=M//128
C=S*B*U**2
endpoints=[[sum(a*x for a,x in zip(w,col)) for col in zip(*basis)] for w in rows]
peak=0;adjusted=0;fixed=0
for j in range(M+1):
 k=min(127,j//S);r=j-k*S
 goal=estimate(2+133*j/(16*M))
 err=sum(abs((S-r)*x+r*y-S*B*z) for x,y,z in zip(endpoints[k],endpoints[k+1],goal))
 peak=max(peak,err)
 # The sum of absolute signed weights is convex along each affine segment.
 # For centered binary16 the two store errors together are <= 1/4096.
 norm=sum(abs((S-r)*a+r*b) for a,b in zip(rows[k],rows[k+1]))
 adjusted=max(adjusted,err*2048+norm*U**2)
 fixed=max(fixed,err*2047+norm*U**2)
from fractions import Fraction as F
total=F(255,2)*(F(peak,C)+F(3,2**34)+F(133,16*M*4))
print('Alternate continuum error bound',float(total))
assert total<2
witnesses=matrix('faces.csv')
assert len(witnesses)==8 and all(len(w)==100 and max(map(abs,w))<=32767 for w in witnesses)
minimum=10**100
for col,v in enumerate((2.,3.,7.,10.3125)):
 target=estimate(v)
 for z,sign in zip(witnesses,itertools.product((1,),(-1,1),(-1,1),(-1,1))):
  minimum=min(minimum,sign[col]*sum(a*b for a,b in zip(z,target)))
lower=F(255,2)*(F(minimum,32767*U**2)-F(1,2**34))
assert lower>F(16,5)
print('Alternate lower bound',float(lower))

for label,part,den in (("centered binary16, two writes",adjusted,2048),("11-bit nearest, final only",fixed,2047)):
 cap=F(255,2)*(F(part,C*den)+F(3,2**34)+F(133,16*M*4))
 assert cap<F(2)
 print(label,"upper bound",float(cap))
