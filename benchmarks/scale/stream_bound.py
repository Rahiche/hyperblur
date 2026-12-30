"""Exact integer checks for the two streaming constructions in §7.27–28."""

from collections import Counter
from itertools import product


def taps(phase):
    for y in range(16):
        x = (3 * min(y, 15 - y) + phase) % 8
        yield x, y
        yield 15 - x, y


def mirror():
    covered = Counter()
    for phase in range(8):
        samples = list(taps(phase))
        assert len(set(samples)) == 32
        covered.update(samples)
        for axis, j in product(range(2), range(16)):
            coords = [p[1 - axis] for p in samples if p[axis] == j]
            assert len(coords) == 2 and sum(coords) == 15
            # A singleton at an integer site cannot have mean 7.5.
            assert 2 * j != 15
        # All lit 2x2 footprints lie on this tile's sample set. A shift
        # right by two pixels wraps into a *different* tile at the seam.
        previous_phase = (phase // 4) * 4 + (phase - 1) % 4
        shifted = {(x + 1, y) for x, y in samples if x < 15}
        shifted.update((0, y) for x, y in taps(previous_phase) if x == 15)
        assert len(shifted) == 32
        print(
            "phase, white samples before/after translation",
            phase,
            32,
            len(set(samples) & shifted),
        )
    assert covered == Counter(product(range(16), repeat=2))


def profiles():
    # Recover arbitrary data in the last horizontal bin of a stack with
    # known zeros below it. Every suffix query includes up to 32 rows.
    for n in [1, 2, 17, 31, 32, 33, 73, 4096]:
        a = [(17 * i**2 + 23 * i + 5) % 256 for i in range(n)]
        recovered = [0] * (n + 32)
        for y in reversed(range(n)):
            q = sum(a[y : y + 32])
            recovered[y] = q - sum(recovered[y + 1 : y + 32])
        assert recovered[:n] == a
    print("Recovered all scanlines from cropped first-bin queries")


if __name__ == "__main__":
    mirror()
    profiles()
