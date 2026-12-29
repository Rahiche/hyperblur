"""Search invertible four-bit row and tile maps for low filtered alias energy.
Run with Python 3.10+ from any directory. Only standard library modules needed.
"""
import itertools
import math
from frequency import axis, cis, response
from validate import check_rule

BITS = (1, 2, 4, 8)
R = BITS[::-1]
OLD = tuple(x ^ 15 for x in R)
F = (11, 14, 7, 13)
A = (11, 7, 9, 1)


def expand(cols):
    values = [0]
    for column in cols:
        values += [column ^ v for v in values]
    return tuple(values)


def transpose(cols):
    return tuple(sum(b for b, col in zip(BITS, cols) if col & mask) for mask in BITS)


def invertible(prefix=()):
    if len(prefix) == 4:
        yield prefix
        return
    span = expand(prefix)
    for col in range(1, 16):
        if col not in span:
            yield from invertible(prefix + (col,))


def energy(t, k):
    val = math.cos(math.pi*t/32)**2
    for b in BITS:
        trig = math.sin if k & b else math.cos
        val *= trig(math.pi*t*b/16)**2
    return val


def gain(t):
    return [abs(response(t))**2, abs(response(t+0.5))**2,
            (abs(response(t+0.25))**2+abs(response(t-0.25))**2)*0.5]


def validate():
    rows, shifts = expand(F), expand(A)
    check_rule(lambda i, g: rows[i]^shifts[g])
    assert len({s^g for g,s in enumerate(shifts)}) == 16
    for old in [expand(OLD), expand(R)]:
        for seed in range(16):
            assert sum((rows[i]^shifts[g]) == (old[i]^g^seed)
                       for g in range(16) for i in range(16)) == 16
    # Independently check the seed-averaged score via a direct DFT of
    # all 16 coarse samples with the dense coefficient subtracted.
    ft, at = expand(transpose(F)), expand(transpose(A))
    for u,v in [(0.3,0.7), (3.2,-1.23), (0.25,3.75), (2,6), (11.52,9.25)]:
        x,y = axis(u),axis(v)
        predicted = sum(energy(u,k)*energy(v,ft[k])*
                        gain(u)[min(2,at[k]>>2)]*gain(v)[min(2,at[k]&3)]
                        for k in range(1,16))
        observed = 0
        for seed in range(16):
            z = [sum(x[rows[i]^s^seed]*y[i] for i in range(16))/16-sum(x)*sum(y)/256
                 for s in shifts]
            for a,b in itertools.product(range(4),repeat=2):
                dft = sum(q*cis(-(a*(g//4)+b*(g%4))/4) for g,q in enumerate(z))/16
                observed += abs(dft*response(u+a/4)*response(v+b/4))**2/16
        assert abs(predicted-observed)<1e-12, (predicted,observed)
    print('Aligned masks and direct Fourier checks passed.')


def tensor(n, power):
    # Positive quadrant, midpoint quadrature, frequencies in cycles per tile.
    u = [(i + 0.5)*16/n for i in range(n)]
    spectral = [[(x*x+y*y+0.05**2)**(-power/2) for y in u] for x in u]
    gains = [gain(t) for t in u]
    vectors = {(k,c): [energy(t,k)*g[c] for t,g in zip(u,gains)]
               for k in range(1,16) for c in range(3)}
    def dot(a,b):
        return sum(x*y for x,y in zip(a,b))
    table = {}
    for key, vec in vectors.items():
        row = [dot(vec,w) for w in spectral]
        for other, col in vectors.items():
            table[key,other] = dot(row,col)*(16/n)**2
    return [[[table[(k,min(2,c>>2)),(l,min(2,c&3))] for c in range(16)]
             if l and k else [] for l in range(16)] for k in range(16)]


def search(n=256, power=2):
    costs = tensor(n,power)
    maps = [(a,expand(transpose(a))) for a in invertible()]
    assert len(maps) == 20160
    # A xor I invertible decorrelates every mask with the old phase address.
    safe = [(a,t) for a,t in maps if len({i^x for i,x in enumerate(t)}) == 16]
    print('phase maps',len(maps),'disjoint from identity',len(safe))
    def best(rules, candidates):
        choices = []
        for f in rules:
            ft = expand(transpose(f))
            rows = [costs[k][ft[k]] for k in range(1,16)]
            for a,at in candidates:
                score = sum(row[c] for row,c in zip(rows,at[1:]))
                choices.append((round(score,15),f,a))
        return min(choices)
    fixed = [(BITS,expand(BITS))]
    cubic = [tuple(b^15 for b in p) for p in itertools.permutations(BITS)]
    for label,rules,allowed in [('original',[OLD],fixed),('reverse',[R],fixed),
                                ('optimized reverse',[R],safe),('phase only',[OLD],safe),
                                ('unrestricted phase',cubic,maps),('joint',cubic,safe)]:
        score,f,a = best(rules,allowed)
        print(label,score,f,a)
        if label=='joint' and n==256 and power==2:
            assert (f,a)==(F,A)


if __name__ == '__main__':
    validate()
    search()
