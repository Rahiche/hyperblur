"""Cross-file consistency of frozen trials. No scratch binaries or image corpus needed."""

import csv
import sys
from hashlib import sha256
from pathlib import Path

import numpy as np
from PIL import Image

d = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("results")


def read(name):
    with (d / (name + ".csv")).open() as src:
        return list(csv.DictReader(src))


seen = set()
for first, last in [
    ("cutoff", "thin"),
    ("blind", "thin2"),
    ("finalstrokes", "finalstrokes"),
]:
    a = {r["sha"]: r for r in read(first) if r["mode"] == "fft"}
    b = {r["sha"]: r for r in read(last) if r["mode"] == "55"}
    assert set(a) == set(b) and not (set(a) & seen)
    for k, r in a.items():
        assert (
            b[k]["value"] == r["value"]
            and b[k]["wrong"] == "0"
            and b[k]["reference"] == r["reference"]
        )
        assert b[k]["enhanced"] != "-1"
    seen.update(a)
assert len(seen) == 460
assert (
    sha256(np.array(Image.open("rounding.png"))).hexdigest()
    in Path("../published/results/witness.csv").read_text()
)
for group, prefix, n in [("hard", "allten", 10), ("main", "last", 6)]:
    refs = {
        r["case"]: r["reference"]
        for r in read("quality")
        if r["group"] == group and r["mode"] == "55"
    }
    assert len(refs) == n
    for seed in [642317, 171431]:
        rows = [r for r in read(f"{prefix}_{seed}") if r["mode"] == "55"]
        assert len(rows) == n * (4 if n == 6 else 3)
        assert {r["case"] for r in rows} == set(refs)
        assert all(r["enhanced"] != "-1" and r["sha"] == refs[r["case"]] for r in rows)
assert (
    sum(
        int(r["diff"])
        for r in read("quality")
        if r["group"] == "hard" and r["mode"] == "old"
    )
    == 35
)
for version in ("", "55"):
    r = read("regression" + version)
    assert len(r) == 304 and all(
        a["reference"] == a["actual"] and a["enhanced"] != "-1" for a in r
    )
    r = read("full" + version)
    assert len(r) == 450 and len({a["source"] for a in r}) == 450
    assert all(int(a["diff"]) == 0 for a in r)
    assert sum(a["enhanced"] == "-1" for a in r) == 6
print(
    "PASS 10 whole witnesses, 310 photo cases, 450 full variants and 460 stroke probes."
)
