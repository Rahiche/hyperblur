"""Build and test in temporary storage. No persistent executable."""

import json
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np

from bounds import DEN, HERE, bank
from challenge import nearest, refined
from codec import compand, fields
from model import C, blur, decode, encode, hadamard, local, moments
from packing import SCALES


def main():
    shape = (68, 120)
    rng = np.random.default_rng(570454)
    row = bank(5)[0]
    g = np.zeros(shape)
    g[0, :23] = np.array(row[:0:-1] + row) / DEN
    rs = rng.uniform(-1.0, 1.0, (16, *shape))
    r = rs[0]
    # Generate actual 3840 x 2176 inputs outside the timed section.
    a, b = rng.integers(0, 256, (2, 68 * 32, 120 * 32), dtype=np.int32)
    m, q = moments(a, b)
    # Include a full-range stimulus as a second distribution (bottom half).
    from holdout import DATA

    with np.load(DATA) as data:
        ref = data["drift"][0] / (2**23)
        m[34:] = ref[0, 22:56]
        q[:, 34:] = ref[1:, 22:56]
    w = hadamard(q)
    w[-1] = 0
    expect = [local(m, q, r), local(m, hadamard(w) / 4, r)]
    arrays = [g, rs, np.array([m, *q]), np.array([m, *w[:3]])]
    for mode in ("shared", "quarter"):
        z = encode(m, q, mode)
        arrays.append(z)
        expect.append(local(*decode(z, mode), r))
    rules = json.loads((HERE / "refined.json").read_text())
    packed = []
    tables = np.zeros((3, 5, 1024))
    for i, name in enumerate(["corner", "walsh", "vertex"]):
        bits, curves = rules[name]
        s = np.array(SCALES[name], float)
        u, v = refined(name, rules[name], m, q)
        word = np.zeros(shape, dtype=np.uint32)
        for j, (n, k, x) in enumerate(zip(bits, curves, [u, *fields(name, v)])):
            h = 2 ** (n - 1) - 1
            book = C * s[j] * compand(np.arange(-h, h + 1) / h, k, True)
            tables[i, j, : 2 * h + 1] = book
            word = (word << n) | nearest(x, book).astype(np.uint32)
        packed.append(word)
        expect.append(local(u, v, r))
    payload = b"".join(x.astype("f").tobytes() for x in arrays)
    payload += np.array(packed).tobytes() + tables.astype("f").tobytes()
    with TemporaryDirectory() as folder:
        exe = Path(folder) / "time"
        check = Path(folder) / "check"
        subprocess.run(
            [
                "clang++",
                "-std=c++17",
                "-O3",
                "-mcpu=native",
                "-Wall",
                "-Wextra",
                "-Werror",
                str(HERE / "timing.cpp"),
                "-o",
                str(exe),
            ],
            check=True,
        )
        result = subprocess.run(
            [exe, check], input=payload, stdout=subprocess.PIPE, check=True
        )
        ref = np.array(expect) - C
        target = np.stack([ref, blur(ref, row)], 1)
        got = np.fromfile(check, np.float32).reshape(target.shape)
        err = np.max(abs(got - target), axis=(2, 3))
        print("Peak absolute error by method and stage", err, file=sys.stderr)
        assert np.max(err) < 0.0002
        sys.stdout.buffer.write(result.stdout)


if __name__ == "__main__":
    main()
