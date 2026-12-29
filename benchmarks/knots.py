"""Verify tensor reconstruction against direct cubic on the physical pixel grid."""
import math
from fractions import Fraction as Q

from frequency import taps

N = 16
S = 2*N
C = Q(1,48) + Q(1,24*S*S)


def weights(t):
    return ((1-t)**3/6, (4-6*t*t+3*t**3)/6, (1+3*t+3*t*t-3*t**3)/6, t**3/6)


def knot(t, correction):
    d2 = (1-t, 3*t-2, 1-3*t, t)
    w = tuple(a-correction*b for a,b in zip(weights(t),d2))
    assert min(w) >= 0 and sum(w)==1
    return w


def fit(t, correction):
    a = Q(0) if t<Q(1,2) else Q(1,2)
    u = 2*(t-a)
    return tuple((1-u)*x+u*y for x,y in zip(knot(a,correction),knot(a+Q(1,2),correction)))


def filtered(w):
    # Phase relative to a coarse pixel center. Clamped boundary taps can
    # only merge coefficients, and therefore cannot increase their L1 norm.
    return tuple(sum(float(w[j])*taps.get(k-j,0) for j in range(4)) for k in range(-6,10))


def verify():
    phases = [Q(2*i+1,2*S) for i in range(S)]
    ref = [weights(t) for t in phases]
    cert = {}
    for name,c in [('plain',Q(0)),('fit',C)]:
        approx = [fit(t,c) for t in phases]
        if c:
            for start in [0,N]:
                for j in range(4):
                    assert sum(a[j]-b[j] for a,b in zip(approx[start:start+N],ref[start:start+N])) == 0
        a,b = list(map(filtered,approx)),list(map(filtered,ref))
        # For inputs in [0,255] the extremum is attained by setting all
        # pixels with positive error coefficients to white, the rest black.
        def bound(x,y):
            return 255*math.fsum(max(0, u*v-r*s) for u,r in zip(a[x],b[x]) for v,s in zip(a[y],b[y]))
        peak = max((bound(x,y),x,y) for x in range(S) for y in range(S))
        cert[name] = peak[0]
        print(name,'worst pre-quantization channel deviation and phase',peak)
    assert 0.884 < cert['fit'] < 0.885 < 1.508 < cert['plain'] < 1.509


if __name__=='__main__':
    verify()
