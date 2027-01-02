"""Numerical stress cases for the grid filtering and reduction stages. Binary64
approximation except explicit round-to-half after each separable pass. No GPU."""
import math,struct,sys,csv,bisect
from pathlib import Path
R=Path(sys.argv[1])/'Research'
with (R/'bank.csv').open() as f: table=[[int(i)/2**22 for i in row] for row in csv.reader(f)]
knots=[i/2**57 for i in [288230376151711744,402125246954139253,564579374469099472,779170070444464800,1073328347250166344,1486187877032263680]]
def taps(v):
    a,b=.01,1.
    for _ in range(55):
        u=(a+b)*.5
        p=[u**(i*i) for i in range(-9,10)]
        norms=[4*sum(p[k::4]) for k in range(4)]
        p=[x/norms[i%4] for i,x in enumerate(p)]
        s=sum(i*i*x for i,x in zip(range(-9,10),p))
        if s>v: b=u
        else: a=u
    assert abs(s-v)<2e-12
    return p
def kernel(p): return [x*y for y in p for x in p]
def half(x): return struct.unpack('e',struct.pack('e',x))[0]
def dot(a,b): return sum(x*y for x,y in zip(a,b))
def centered(p,X):
    lines=[half(dot(X[j:j+19],p)-.5) for j in range(0,361,19)]
    return .5+half(dot(lines,p))
six=list(map(taps,knots))
four=list(map(taps,[2,3.25,5.5,10.3125]))
S=list(map(kernel,six))
F=list(map(kernel,four))
worst=(-1,)
peak=(-1,)
for n in range(2049):
    v=2+8.3125*n/2048
    i=min(bisect.bisect_right(knots,v)-1,4)
    alpha=round(8191*(v-knots[i])/(knots[i+1]-knots[i]))/8191
    s=[(1-alpha)*x+alpha*y for x,y in zip(S[i],S[i+1])]
    row=min(n//16,127)
    f=n/16-row
    w=[(1-f)*x+f*y for x,y in zip(table[row],table[row+1])]
    a=[dot(w,xy) for xy in zip(*F)]
    ref=kernel(taps(v))
    x=[int(z>y) for z,y in zip(a,s)]
    spread=255*(dot(a,x)-dot(s,x))
    if spread>worst[0]:
        worst=(spread,v,dot(ref,x)*255,dot(a,x)*255,dot(s,x)*255,x)
    x=[int(z>y) for z,y in zip(s,ref)]
    score=255*(dot(s,x)-dot(ref,x))
    if score>=1.95:
        output=255*((1-alpha)*centered(six[i],x)+alpha*centered(six[i+1],x))
        truth=255*dot(ref,x)
        if output-truth>peak[0]:
            peak=(output-truth,v,truth,output,truth+score,i,alpha,x)
for name,data in [('four_minus_six',worst),('six_centered_minus_target',peak)]:
    print(name, data[:-1])
    with open(name+'.txt','w') as out:
        for j in range(0,361,19):
            print(''.join(str(z) for z in data[-1][j:j+19]),file=out)
# A one-dimensional source stripe at the full-resolution src texture, held
# constant vertically. The grid step is 32 output pixels at 3840/120.
for phase in range(8):
    src=[255*int((i+phase)%8 in range(2,6)) for i in range(32)]
    subsampled=sum(.5*(src[j-1]+src[j]) for j in (4,12,20,28))/4
    print('source phase, 32-pixel mean, 4-stratum linear shrink',phase,sum(src)/32,subsampled)
