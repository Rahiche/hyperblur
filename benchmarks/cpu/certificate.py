"""Exact worst-case horizontal ramp error for the CPU residual's stored FP32 taps."""
from fractions import Fraction as Q
from pathlib import Path
import argparse
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('platform', choices=('macos', 'linux', 'windows'), nargs='?', default='macos')
target = parser.parse_args().platform
folder = Path(__file__).resolve().parent
if target == 'macos':
    values = subprocess.check_output([folder / 'blur_cpu', 'taps'], text=True)
else:
    values = (folder / target / 'taps.txt').read_text()
taps = [Q(float.fromhex(v)) for v in values.split()]
assert len(taps) == 7 and min(taps) > 0
mass = taps[0] + 2*sum(taps[1:])
assert abs(mass - 1) < Q(1, 10**6)


def cubic(t, c=0):
    """Cubic coefficients at t with a second derivative correction c."""
    z = 1 - t
    return (z**3/6-c*z, Q(2, 3)-t*t+t**3/2-c*(3*t-2),
            Q(2, 3)-z*z+z**3/2-c*(1-3*t), t**3/6-c*t)


def bound(step, correction):
    worst = Q(0)
    width = Q(step, 32)
    for start in range(0, 32, step):
        a = cubic(Q(start, 32), correction)
        b = cubic(Q(start + step, 32), correction)
        assert min(a + b) >= 0 and sum(a) == sum(b) == 1
        error_sum = [Q(0)]*4
        for j in range(step):
            u = Q(2*j + 1, 2*step)
            exact = cubic(Q(start, 32) + width*u)
            delta = [(1-u)*l + u*r - target for l, r, target in zip(a, b, exact)]
            error_sum = [x+y for x, y in zip(error_sum, delta)]
            # Compose horizontal errors with the actual stored taps. A vertical
            # convex cubic after the residual contributes the common mass factor.
            e = [sum(delta[i]*taps[abs(k-i)] for i in range(4) if abs(k-i) <= 6)
                 for k in range(-6, 10)]
            assert sum(e) == 0
            worst = max(worst, 255*mass*sum(abs(v) for v in e)/2)
        if correction:
            assert not any(error_sum)
    return worst


for n in (32, 16):
    for fitted in (False, True):
        c = Q(2*n*n+1, 24*32*32) if fitted else Q(0)
        err = bound(n, c)
        total = err + Q(1, 16)
        print(f'step {n}, fitted {fitted}, peak {float(err):.8f}, including Q3 bound {float(total):.8f}')
        if n == 16 and fitted:
            assert total < Q(617, 1000)
        else:
            assert total > 1
