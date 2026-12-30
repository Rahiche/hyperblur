"""Rebuild positive symmetric taps from the saved quartic fit.

All returned taps are binary32-exact multiples of 2^-24. Use the second
moments of these integers (not the pre-rounding knots) for interpolation.
"""

from math import exp, sqrt

DEN = 1 << 24
OFFSETS = range(-11, 12)
FIT = {
    4: (
        [48, 62.016566, 80.152632, 104],
        [0.02560267, 0.00778846, 0.00649361, 0.00696062],
    ),
    5: (
        [48, 57.818643, 70.435701, 85.386876, 104],
        [0.009458, 0.00503768, 0.00364082, 0.00359302, 0.00382255],
    ),
    7: (
        [48, 54.376421, 62.119602, 70.656247, 80.240207, 91.243319, 104],
        [
            0.00506331,
            0.00265544,
            0.00174805,
            0.00154439,
            0.00150411,
            0.00156228,
            0.00164191,
        ],
    ),
}


GAUSSIAN_FIT = {
    4: (
        [48.0, 61.511791, 79.681816, 104.0],
        [0.007083, 0.00696399, 0.00684631, 0.00730841],
    ),
    5: (
        [48.0, 57.703386, 70.020581, 85.124849, 104.0],
        [0.00375071, 0.00369016, 0.00375121, 0.00371294, 0.00394679],
    ),
    7: (
        [48.0, 54.207537, 61.450017, 69.981864, 79.717191, 90.945603, 104.0],
        [
            0.00161351,
            0.00156738,
            0.0016073,
            0.00162096,
            0.00158511,
            0.00164422,
            0.00172464,
        ],
    ),
}


def moment(w):
    return 2 * sum(i * i * t for i, t in enumerate(w))


def fit(s, b, phases=4):
    assert phases in (1, 4)
    v = (s / 32) ** 2 - 0.25
    lo, hi = -1.0, 3.0
    for _ in range(60):
        a = (lo + hi) / 2
        r = [exp(-a * i * i / v - b * (i * i / v) ** 2) for i in range(12)]
        z = [sum(r[abs(j)] for j in OFFSETS if j % phases == k) for k in range(phases)]
        tap = [x / (phases * z[i % phases]) for i, x in enumerate(r)]
        if moment(tap) > v:
            lo = a
        else:
            hi = a
    n = [round(x * DEN) for x in tap]
    if phases == 4:
        n[0] = DEN // 4 - 2 * (n[4] + n[8])
        n[1] = DEN // 4 - sum(n[3::2])
        n[2] = DEN // 8 - n[6] - n[10]
    if s == 48 or s == 104:
        delta = round(v * DEN) - moment(n)
        if phases == 4:
            assert delta % 16 == 0
            n[3] += delta // 16
            n[1] -= delta // 16
        else:
            assert delta % 2 == 0
            n[1] += delta // 2
    if phases == 1:
        n[0] = DEN - 2 * sum(n[1:])
    assert min(n) >= 0 and all(n[i] >= n[i + 1] for i in range(11))
    assert all(
        sum(n[abs(i)] for i in OFFSETS if i % phases == k) == DEN // phases
        for k in range(phases)
    )
    return n


def bank(k, kind="fit", phases=4):
    if kind == "fit":
        tables = FIT if phases == 4 else GAUSSIAN_FIT
        return [fit(s, b, phases) for s, b in zip(*tables[k])]
    if kind not in ("even", "log"):
        raise ValueError(kind)
    ss = [
        48 + 56 * i / (k - 1) if kind == "even" else 48 * (104 / 48) ** (i / (k - 1))
        for i in range(k)
    ]
    ss[-1] = 104
    return [fit(s, 0, phases) for s in ss]


def sigmas(w):
    return [sqrt(1024 * moment(n) / DEN + 256) for n in w]
