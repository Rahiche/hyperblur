"""Check the two stress patches by rational bounds, including exact nearest-half
stores for the six-response counterexample. Python 3, assertions required."""
from fractions import Fraction as Q
from pathlib import Path
import sys,csv
R=Path(sys.argv[1])/'Research'
indices=range(-9,10)
knots=[Q(i,2**57) for i in [288230376151711744,402125246954139253,564579374469099472,779170070444464800,1073328347250166344,1486187877032263680]]
def patch(name):
    rows=Path(name+'.txt').read_text().splitlines()
    assert len(rows)==19 and all(len(line)==19 and set(line)<=set('01') for line in rows)
    return [list(map(int,r)) for r in rows]
def powers(t):
    # Multiply all monomials by the denominator to power 81 so all are integers
    return [t.numerator**(i*i)*t.denominator**(81-i*i) for i in indices]
def moment(t):
    powers_t=powers(t)
    return sum(Q(sum(a*(i-9)**2 for i,a in enumerate(powers_t) if i%4==r),4*sum(powers_t[r::4])) for r in range(4))
def bounds(v):
    l,h=Q(1,2),Q(1)
    assert moment(l)<v<moment(h)
    for _ in range(74):
        m=(l+h)/2
        if moment(m)<v: l=m
        else: h=m
    assert moment(l)<v<=moment(h)
    p,q=powers(l),powers(h)
    scale=2**76
    # Powers of l and h were normalized by different 81st powers
    pl=[x*h.denominator**81 for x in p]
    qh=[x*l.denominator**81 for x in q]
    low=[Q((x*scale)//(4*sum(qh[i%4::4])),scale) for i,x in enumerate(pl)]
    high=[Q(-((-x*scale)//(4*sum(pl[i%4::4]))),scale) for i,x in enumerate(qh)]
    assert sum(low)<=1<=sum(high)
    return (low,high)
def dot(x,y): return sum(a*b for a,b in zip(x,y))
def rn16(x):
    # Within [-.5,.5], subnormals through exponents -14 to -1.
    assert abs(x)<=Q(1,2)
    step=Q(1,2**24)
    while abs(x)>=2048*step: step*=2
    return round(x/step)*step
def response(X,v,fp16=False):
    a,b=bounds(v)
    L,H=([dot(row,t) for row in X] for t in (a,b))
    if not fp16: return 255*dot(a,L),255*dot(b,H)
    C=[]
    for lo,hi in zip(L,H):
        q=rn16((2*lo-1)/2)
        assert q==rn16(min(Q(1,2),(2*hi-1)/2))
        C.append(q)
    lo=sum(min(x*c,y*c) for x,y,c in zip(a,b,C))
    hi=sum(max(x*c,y*c) for x,y,c in zip(a,b,C))
    assert rn16(lo)==rn16(hi)
    return (255*(rn16(lo)+Q(1,2)),)*2
def mix(weights,values):
    pairs=[(w*lo,w*hi) for w,(lo,hi) in zip(weights,values)]
    return sum(map(min,pairs)),sum(map(max,pairs))
def six(X,v,fp16=False):
    p,q=next((p,q) for p,q in zip(knots,knots[1:]) if p<v<q)
    t=(v-p)/(q-p)*8191
    assert 2*(t-t.numerator//t.denominator)!=1
    w=Q(round(t),8191)
    print('six level mix',w)
    return mix([1-w,w],[response(X,z,fp16) for z in [p,q]])
def four(X,v):
    with open(R/'bank.csv') as f: table=[[Q(int(x),2**22) for x in row] for row in csv.reader(f)]
    u=(v-2)*128/Q(133,16)
    j=int(u)
    w=u-j
    weights=[(1-w)*x+w*y for x,y in zip(table[j],table[j+1])]
    return mix(weights,[response(X,t) for t in [2,Q(13,4),Q(11,2),Q(165,16)]])
def print_bounds(label,pair):
    l,h=pair
    scale=10**10
    assert 0<=h-l<Q(1,10**12)
    print(label,f'[{l*scale//1}/{scale}, {-((-h)*scale//1)}/{scale}]',f'≈ {float(l):.10f}')
X=patch('six_centered_minus_target')
v=Q(4626068115234375,10**15)
print('v',v)
ideal=response(X,v)
unrounded=six(X,v)
packed=six(X,v,True)
print_bounds('target',ideal)
print_bounds('six',unrounded)
print_bounds('six after two centered binary16 stores',packed)
assert unrounded[1]-ideal[0]<2 and packed[0]-ideal[1]>Q(20078,10000)
print('PASS: six exact error < 2 and centered storage error > 2.0078')
Y=patch('four_minus_six')
v=Q(6416015625,10**9)
print('v',v)
s=six(Y,v)
f=four(Y,v)
print_bounds('target',response(Y,v))
print_bounds('six',s)
print_bounds('four',f)
assert f[0]-s[1]>Q(2027,1000)
print('PASS: difference > 2.027 before packing')
