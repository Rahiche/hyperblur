#!/usr/bin/env python3
"""Stand-alone integer audit of bank.csv and faces.csv. Python 3.10+.

Usage: python3 check.py /path/to/Research
Only the two CSVs are read. No project modules, solver, proof logs or libraries.
All tests use exact integers. Float conversions are for printed diagnostics only.
"""
import csv
import hashlib
import sys
from fractions import Fraction as F
from functools import lru_cache
from itertools import product
from math import comb
from pathlib import Path

if not __debug__:
    raise RuntimeError("Assertions required")
root = Path(sys.argv[1] if len(sys.argv)>1 else ".")
def load(name, n, m):
    raw = (root/name).read_bytes()
    print(name, hashlib.sha256(raw).hexdigest())
    rows = [tuple(map(int, row)) for row in csv.reader(raw.decode().splitlines())]
    assert len(rows)==n and all(len(row)==m for row in rows)
    return rows
bank = load("bank.csv",129,4)
faces = load("faces.csv",8,100)
offsets = tuple(range(-9,10))
coords = tuple(product(offsets, repeat=2))
B = 2**22
q = (32,52,88,165)
knots = tuple(F(e,16) for e in q)
nodes = tuple(2+F(j*133,2048) for j in range(129))
dot = lambda a,b: sum(x*y for x,y in zip(a,b,strict=True))
for j,w in enumerate(bank):
    assert sum(w)==B and dot(w,knots)==nodes[j]*B
    assert all(abs(c)<2**24 for c in w)
maxnorm = max(F(sum(map(abs,w)),B) for w in bank)
assert maxnorm < F("1.800112")
print("129 exact row sums and moments, max norm",maxnorm, float(maxnorm))

# y=t^8.  p_i=P_i/G, v=U/G. Coefficient tuples start at the constant.
def mul(a,b):
    out=[0]*(len(a)+len(b)-1)
    for k,c in enumerate(a):
        if c:
            for h,d in enumerate(b):
                out[k+h]+=c*d
    return tuple(out)
def add_all(parts):
    return tuple(map(sum,zip(*parts,strict=True)))
def scale(a,c):
    return tuple(c*x for x in a)
def poly(i):
    # |offset| mod 4 selects an even-multiple, odd, or twice-odd group.
    group={0:0,1:1,2:2,3:1}[i%4]
    e,r=divmod(i*i-group*group,8)
    assert r==0
    return (0,)*e+complements[group]+(0,)*(degree-e-len(complements[group])+1)
d0=(1,0,2,0,0,0,0,0,2)
d1=(1,1,0,1,0,0,1,0,0,0,1)
d2=(2,0,0,0,2)
complements=(mul(d1,d2),mul(d0,d2),mul(d0,d1))
G=scale(mul(mul(d0,d1),d2),4)
degree=len(G)-1
P={i:poly(i) for i in offsets}
assert degree==22
for r in range(4):
    assert scale(add_all(P[i] for i in offsets if i%4==r),4)==G
U=add_all(scale(P[i],i*i) for i in offsets)
# Independent monotonicity check for v(y). Cross-multiply the derivative.
def derivative(a):
    return tuple(k*a[k] for k in range(1,len(a)))
diff=[a-b for a,b in zip(mul(derivative(U),G),mul(U,derivative(G)))]
assert min(diff)>=0 and max(diff)>0
GG,UG=mul(G,G),mul(U,G)
PP=tuple(mul(P[i],P[k]) for i,k in coords)
print("Polynomial identities for all four residue sums and positive dv/dy pass")

def eval_hom(poly,x,d):
    # 2^(d*deg) * polynomial(x/2^d)
    r=poly[-1]
    for k in range(len(poly)-2,-1,-1):
        r=r*x+(poly[k] << (d*(len(poly)-1-k)))
    return r
def bracket(v,bits):
    # Integer bisection. No approximate roots.
    poly=tuple(v.denominator*u-v.numerator*g for u,g in zip(U,G))
    lo,hi=0,1<<bits
    assert eval_hom(poly,lo,bits)<0<eval_hom(poly,hi,bits)
    while hi-lo>1:
        m=(hi+lo)//2
        if eval_hom(poly,m,bits)<=0:
            lo=m
        else:
            hi=m
    assert eval_hom(poly,lo,bits)<=0<=eval_hom(poly,hi,bits)
    return lo,hi

Q=1<<144
@lru_cache(None)
def exact_box(v):
    bits=212
    a,b=bracket(v,bits)
    def bound(x,d,ceil):
        p={i:eval_hom(P[i],x,bits) for i in offsets}
        g=eval_hom(G,d,bits)
        return tuple((Q*p[i]*p[k]+(g*g-1 if ceil else 0))//(g*g) for i,k in coords)
    lo,hi=bound(a,b,False),bound(b,a,True)
    assert all(0<=u<=w<=u+2 for u,w in zip(lo,hi))
    return lo,hi
def interval_dot(c,box):
    lo,hi=box
    return (sum(a*(u if a>=0 else w) for a,u,w in zip(c,lo,hi)),
            sum(a*(w if a>=0 else u) for a,u,w in zip(c,lo,hi)))
targets=[exact_box(F(v)) for v in (2,3,7,F(165,16))]
margins=[]
for row,tail in zip(faces,product((-1,1),repeat=3)):
    assert max(map(abs,row))<=32767
    z=tuple(row[10*abs(i)+abs(k)] for i,k in coords)
    for flip in (1,-1):
        for s,t in zip((1,)+tail,targets):
            a,b=interval_dot(scale(z,flip),t)
            margins.append(F(255*(a if flip*s>0 else -b),2*32767*Q))
assert len(margins)==64 and min(margins)>F("3.23630129")
print("64 signed face inequalities, minimum lower margin",float(min(margins)))

# For each kernel element use the midpoint c/(2Q) with error <=1/Q.
# All exact mixtures are within 2/Q in every entry by maxnorm < 2.
basis=[exact_box(v) for v in knots]
centers=[tuple(a+b for a,b in zip(*t)) for t in basis]
mixed=[tuple(dot(w,col) for col in zip(*centers)) for w in bank]
minval,j,k=min((min(row)-4*B,j,row.index(min(row))) for j,row in enumerate(mixed))
assert minval>0
print("46,569 mixed endpoint entries, strict minimum lower bound",
      float(F(minval,2*Q*B)),"at row",j,"entry",coords[k])

# Positive rational control vectors on [a/2^b,c/2^b].
# Substitute y=(a+c z)/(2^b*(1+z)), z>=0. Multiply degree-44
# polynomials through by [2^b*(1+z)]^44. A quotient by transformed GG
# is now a convex combination of its coefficient-wise ratios.
N=2*degree
def monomials(a,c,b):
    f=[comb(N,k) for k in range(N+1)]
    for e in range(N+1):
        yield tuple(x << ((N-e)*b) for x in f)
        if e<N:
            h=[f[0]]
            for k in range(1,N):
                h.append(f[k]-h[k-1])
            assert h[-1]==f[-1]
            f=[a*u+c*v for u,v in zip(h+[0],[0]+h)]
def controls(j,a,c,b):
    assert 0<a<c<1<<b
    for k,col in enumerate(zip(*monomials(a,c,b))):
        def coeff(h):
            return sum(x*y for x,y in zip(h,col) if x)
        g=coeff(GG)
        assert g>0
        u=2048*(coeff(UG)-2*g)-133*j*g
        l,r=133*g-u,u
        denom=133*g*B
        # Target numerator for each ordered pair. Deduplicate equal polynomials.
        values={h:coeff(h) for h in unique}
        resid=sum(abs(l*x+r*y-2*Q*133*B*values[h]) for x,y,h in
                  zip(mixed[j],mixed[j+1],PP))
        # L1 correction for the midpoint approximation on true segment only.
        err=resid+4*361*denom
        norm=sum(abs(l*x+r*y) for x,y in zip(bank[j],bank[j+1]))
        # 255/2 times L1 residual plus 255*(per-field error)*norm.
        yield k,err,norm,denom
unique=set(PP)
bits=40
roots=[bracket(v,bits) for v in nodes]
cases=(("ideal",0),("centered binary16 x2",4096),("uniform 11-bit x1",4094))
peaks=[(0,1,None,None)]*len(cases)
for j in range(128):
    for k,err,norm,denom in controls(j,roots[j][0],roots[j+1][1],bits):
        for i,(_,d) in enumerate(cases):
            # err/(2Q denom), norm/denom
            num=255*(err*d+4*Q*norm if d else err)
            den=4*Q*denom*(d or 1)
            if num*peaks[i][1]>peaks[i][0]*den:
                peaks[i]=(num,den,j,k)
for (name,d),(num,den,j,k) in zip(cases,peaks):
    print(name,"continuum upper bound",float(F(num,den)),"at control",j,k)
    assert F(num,den)<F({0:"1.856778",4096:"1.943250",4094:"1.943305"}[d])
print("PASS on all 128 closed intervals and all 5,760 weighted controls.")

# Exact binary witnesses for tempting stronger guarantees. For v=2 select
# a subset just below half of the total mass to defeat b=1,...,6.
def close_to_half():
    weights=basis[0][1]
    patch=[0]*361
    remain=Q//2-1
    for i in sorted(range(361),key=weights.__getitem__,reverse=True):
        if remain>=weights[i]:
            patch[i]=1
            remain-=weights[i]
    return patch

def residual_patch(j,flip):
    # Positive support of the signed mixture error, then flip two pixels.
    g=exact_box(nodes[j])
    mask=[]
    for i,x in enumerate(mixed[j]):
        assert x-4*B>2*B*g[1][i] or x+4*B<2*B*g[0][i]
        mask.append(int(x>2*B*g[0][i]))
    for h in flip:
        mask[coords.index(h)]^=1
    return mask

def nearest(lo,hi,den):
    value=(2*lo+den)//(2*den)
    assert (2*value-1)*den<2*lo<=2*hi<(2*value+1)*den
    return value

def counterexample(j,patch,depths):
    target=exact_box(nodes[j])
    tlo,thi=interval_dot(patch,target)
    fields=tuple(interval_dot(patch,t) for t in basis)
    lo,hi=interval_dot(bank[j],tuple(zip(*fields)))
    for b in depths:
        if b:
            d=2**b-1
            packed=[nearest(a*d,c*d,Q) for a,c in fields]
            pred=F(255*dot(bank[j],packed),d*B)
        else:
            packed="output only"
            pred=F(nearest(255*lo,255*hi,Q*B))
        err=max(pred-F(255*thi,Q), F(255*tlo,Q)-pred)
        assert err>2
        print("node",j,"v",nodes[j],"depth",b,"packed",packed,
              "exact target",float(F(255*tlo,Q)),"ideal",float(F(255*lo,B*Q)),
              "prediction",float(pred),"lower error",float(err))
    print("Binary input row masks (low bit = column -9)",*(format(sum(p<<k for k,p in enumerate(patch[t:t+19])),"05x") for t in range(0,361,19)))

counterexample(0,close_to_half(),range(1,7))
counterexample(93,residual_patch(93,[(0,0),(1,5)]),[7])
counterexample(93,residual_patch(93,[(2,4),(5,8)]),[8])
counterexample(93,residual_patch(93,[(2,4),(4,4)]),[9])
counterexample(38,residual_patch(38,[(1,2),(3,5)]),[10])
counterexample(37,residual_patch(37,[(3,5),(3,7)]),[0])
print("PASS. Nearest uniform final-field storage fails for every b=1,...,10.")
print("PASS. Rounding only the predicted output can exceed 2 vs the real target.")

# Is nonnegative ideal mixing inherited after nearest rounding?
for i,j,d in [(1,6,2047),(4,5,4096)]:
    fields=[]
    for t in basis:
        if d==2047:
            fields.append(nearest(*(d*p[coords.index((i,j))] for p in t),Q))
        else:
            # Centered binary16. For these small impulse responses both
            # centered values stay in [-.5,-.25] where spacing is 1/4096.
            col=[sum(v for v,(a,b) in zip(p,coords) if b==j) for p in t]
            row=[sum(v for v,(a,b) in zip(p,coords) if a==i) for p in t]
            assert max(col)<Q//4
            u=nearest(*(x*d for x in col),Q)
            assert u<=d//4 and max(row)<Q
            fields.append(nearest(*(x*u for x in row),Q))
    predicted=F(255*dot(fields,bank[11]),B*d)
    assert predicted<0
    print("White impulse",(i,j),"node 11, denominator",d,"fields",fields,
          "signed result",float(predicted))

# An actual binary response error near the largest ideal control bound.
s=F(10,44)
v=nodes[37]*(1-s)+nodes[38]*s
t=exact_box(v)
n,m=s.numerator,s.denominator
u,vh=mixed[37],mixed[38]
lower=sum(max(0,(m-n)*a+n*b-4*B*m-2*B*m*c) for a,b,c in zip(u,vh,t[1]))
actual=F(255*lower,2*Q*B*m)
assert actual>F("1.856748")
print("Ideal worst-case error lower bound at",v,float(actual))
