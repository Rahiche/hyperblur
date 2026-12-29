"""Ideal infinite-image model at S=32, sigma=64. No measured GPU data here."""
import csv
import cmath
import math
import sys

from validate import footprint

S = 32
variance = 4 - 5/12 + 1/(12*S*S)
radius = math.ceil(3*math.sqrt(variance))
indices = range(-radius, radius+1)


def weights():
    raw = {i: math.exp(-i*i/(2*variance)) for i in indices}
    mass = [sum(w for i,w in raw.items() if i%4 == r) for r in range(4)]
    q = {i: raw[i]/(4*mass[i%4]) for i in indices}
    mu = [4*sum(w*i*i for i,w in q.items() if i%4 == r) for r in range(4)]
    delta = {i: i*i-mu[i%4] for i in indices}
    b = ((variance-sum(w*i*i for i,w in q.items())) /
         sum(w*delta[i]**2 for i,w in q.items()))
    v = {i: w*(1+b*delta[i]) for i,w in q.items()}
    assert min(v.values()) > 0
    assert abs(sum(w*i*i for i,w in v.items())-variance) < 1e-12
    for r in range(4):
        assert abs(sum(w for i,w in v.items() if i%4 == r)-0.25) < 1e-12
    return v


taps = weights()


def cis(turns):
    return cmath.exp(2j*math.pi*turns)


def response(f):
    return sum(v*cis(f*i) for i,v in taps.items())


def axis(f):
    # Average a complex plane wave over each pair of adjacent texels.
    vals = [cis(f*((x+.5)/S-.5)) for x in range(S)]
    return [(a+b)*.5 for a,b in zip(vals[::2], vals[1::2])]


def error(u, v, rule):
    # Factor out the carrier. A 4x4 DFT yields all sixteen coarse sidebands.
    # Parseval gives RMS over the sixteen coarse output phases.
    x, y = axis(u), axis(v)
    samples = []
    for phase in range(16):
        if rule == 'dense':
            z = sum(x)*sum(y)/256
        elif rule == 'grid':
            # Regular bilinear grid reads pixels 3,4 at the first center.
            z = math.prod(sum(cis(f*((k+.5)/S-.5)) for k in
                              (3,4,11,12,19,20,27,28))/8 for f in (u,v))
        else:
            col = (lambda i: footprint(i, phase)) if rule == 'coverage' else (
                lambda i: int(f'{i:04b}'[::-1], 2) ^ phase)
            z = sum(x[col(i)]*y[i] for i in range(16))/16
        samples.append(z)
    target = sum(x)*sum(y)/256 * response(u)*response(v)
    sq = 0
    for a in range(4):
        for b in range(4):
            coeff = sum(z*cis(-(a*(p//4)+b*(p%4))/4) for p,z in enumerate(samples))/16
            actual = coeff*response(u+a/4)*response(v+b/4)
            sq += abs(actual - (target if (a,b)==(0,0) else 0))**2
    return math.sqrt(sq)


def impulse():
    # Mixture of translated cubic B-splines on physical pixel centers.
    def cubic(x):
        t = abs(x)
        return (4-6*t*t+3*t**3)/6 if t<1 else max(2-t,0)**3/6
    mass = moment = 0
    for x in range(-(radius+2)*S, (radius+2)*S):
        val = sum(w*cubic((x+.5)/S-i) for i,w in taps.items())
        mass += val
        moment += val*(x+.5)**2
    assert abs(mass-S) < 1e-9
    print(f"conditional impulse sigma {math.sqrt(moment/mass):.6f}, "
          f"RMS with uniform within-tile offsets {math.sqrt(moment/mass+(S*S-1)/12):.6f}", file=sys.stderr)


if __name__ == '__main__':
    impulse()
    out = csv.writer(sys.stdout, lineterminator='\n')
    out.writerow(['cycles_per_tile','degrees','coverage','bit_reverse','regular_grid'])
    for f in (.01,.02,.04,.08,.125,.25,.5,.75,1,2,3,4,6,8,12,15):
        for angle in range(0,180,5):
            u,v = f*math.cos(math.radians(angle)), f*math.sin(math.radians(angle))
            out.writerow([f, angle, *(f'{error(u,v,r):.9g}' for r in ('coverage','reverse','grid'))])
