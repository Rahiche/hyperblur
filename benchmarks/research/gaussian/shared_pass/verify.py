"""Validate every stored observation used in the final comparison."""

import csv
from pathlib import Path
from xml.etree import ElementTree


def load(name):
    with (Path("results") / (name + ".csv")).open() as f:
        return list(csv.DictReader(f))


prev = list(
    csv.DictReader(Path("../authors/results/quality.csv").read_text().splitlines())
)
gold = {
    x["case"]: x["reference"]
    for x in prev
    if x["group"] in ["main", "hard"] and x["mode"] == "55"
}
gold.update({x["scene"]: x["reference"] for x in load("ref") + load("extra")})
assert len(gold) == 28
for family, counts, seeds, n in [
    ("end_", 10, (178349, 500251), 4),
    ("retest_", 2, (32911, 828811), 3),
]:
    signatures = {}
    for seed in seeds:
        for section, amount in [
            ("main", 6),
            ("fresh", 3),
            ("extra", 3),
            ("hard", 10),
            ("small", 6),
        ]:
            data = load(f"{family}{section}_{seed}")
            assert len(data) == amount * (n + 2) * (
                min(counts, 6) if section in ("small", "hard") else counts
            )
            for a in data:
                key = a["method"], a["scene"]
                assert (
                    int(a["diff"]) == 0
                    and int(a["enhanced"]) >= 0
                    and a["sha"] == gold[a["scene"]]
                )
                signature = tuple(
                    a[k] for k in ("first", "second", "third", "full", "enhanced")
                )
                assert signatures.setdefault(key, signature) == signature
                if "Dot" in key[0]:
                    normal = key[0].replace("Dot", ""), key[1]
                    if normal in signatures:
                        assert signatures[normal][:3] == signature[:3]
    for key, sig in signatures.items():
        if "Dot" in key[0]:
            assert signatures[key[0].replace("Dot", ""), key[1]][:3] == sig[:3]
    print(
        family,
        len(signatures),
        "method-scene pairs, two launches, all reference hashes and paired gate counts agree",
    )
data = load("audit")
for m in ["p12_hb", "p12_same8", "z12_hb", "z12_hbDot"]:
    points = [a for a in data if a["method"] == m]
    assert len(points) == 358 and all(
        a["reference"] == a["sha"] and not int(a["diff"]) for a in points
    )
    print(
        m,
        "full audit",
        len(points),
        "RGB count",
        sum(int(a["width"]) * int(a["height"]) * 3 for a in points),
    )
all_counts = sum(int(a["width"]) * int(a["height"]) * 3 for a in points)
for section in ["main", "fresh", "extra", "small", "hard"]:
    data = load(f"retest_{section}_32911")
    all_counts += sum(
        int(a["width"]) * int(a["height"]) * 3
        for a in data
        if a["method"] == "p12_hb" and a["trial"] == "0"
    )
print("Total across 386 comparisons for P12 and order 8, excluding tails", all_counts)
records = {}
fail = set()
for name, n in [
    ("three_356821", 180),
    ("holes_23131", 180),
    ("holes_813421", 250),
    ("slant_165211", 250),
    ("comb_76461", 250),
]:
    data = load("end_" + name)
    confirm = load("retest_" + name)
    assert len(confirm) == n and {a["sha"] for a in confirm} == {a["sha"] for a in data}
    assert all(a["method"] == "p12_same8" and int(a["wrong"]) == 0 for a in confirm)
    assert len({a["sha"] for a in data}) == n
    for a in data:
        if a["method"] == "hb":
            records[a["sha"]] = a
            if int(a["wrong"]):
                fail.add(a["sha"])
        else:
            assert int(a["wrong"]) == 0
print("Gap probes", len(records), "distinct input hashes, original failures", len(fail))
assert fail == {
    a["input"] for a in load("audit") if a["method"] == "base_hb" and int(a["diff"])
}
assert len(fail) == 54
assert len(load("validation")) == 25
print(
    "DCT maximum direct error", max(float(a["peak_error"]) for a in load("validation"))
)
print(
    "Oracle maximum direct error",
    max(float(a["probe_error"]) for a in load("extra") + load("ref")),
)
ElementTree.parse("results/paired.svg")
