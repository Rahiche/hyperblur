"""Separate before/after check for the clamped boundary refinement."""

import argparse
import hashlib
from statistics import median

from audit import (
    OUT,
    QUALITY,
    ROOT,
    STAGES,
    check,
    group,
    materialize,
    no_loss,
    read,
    rows,
)
from policy import SIGMAS


def compare(check_sources):
    path = OUT / "initial"
    if check_sources:
        for line in (path / "sources.sha256").read_text().splitlines():
            digest, name = line.split()
            check(
                hashlib.sha256((ROOT / name).read_bytes()).hexdigest() == digest, name
            )
    old = read(path, "settings.json")["binary_sha256"]
    new = read(OUT, "settings.json")["binary_sha256"]
    for key, digest in old.items():
        check(
            (new[key] != digest) == (key == "cpu/libhyperblur.so"),
            "Unexpected binary change",
        )
    first = group(rows(path / "test"))
    final = group(rows(OUT / "test"))
    check(
        set(first)
        == {(s, n) for s in SIGMAS for n in ("precise", "imagej", "imagej-tight")},
        "Initial methods",
    )
    for (s, n), batch in first.items():
        check([int(r["i"]) for r in batch] == list(STAGES["test"]), "Initial pairing")
        for a, b in zip(batch, final[s, n]):
            check(a["cpu"] == b["cpu"], "Core assignment")
            if n != "precise":
                check(all(a[k] == b[k] for k in QUALITY), "ImageJ scores changed")
            trials = [float(a["t" + str(k)]) for k in range(3)]
            check(min(trials) > 0 and median(trials) == float(a["ms"]), "Initial times")
    for s in SIGMAS:
        before, after = first[s, "precise"], final[s, "precise"]
        for target in ("imagej", "imagej-tight"):
            ref = final[s, target]
            a, b = no_loss(before, ref), no_loss(after, ref)
            yield {
                "sigma": s,
                "target": target,
                "count": len(ref),
                "initial_ms": median(float(r["ms"]) for r in before),
                "final_ms": median(float(r["ms"]) for r in after),
                "initial_pass": a["no_loss"],
                "final_pass": b["no_loss"],
                "initial_boundary_losses": len(ref)
                - a["better_edge_rmse"]
                - a["tied_edge_rmse"],
                "final_boundary_losses": len(ref)
                - b["better_edge_rmse"]
                - b["tied_edge_rmse"],
            }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true")
    parser.add_argument(
        "--check-sources",
        action="store_true",
        help="Use only in a temporary copy after applying initial.patch",
    )
    args = parser.parse_args()
    materialize(
        OUT / "initial" / "comparison.csv",
        list(compare(args.check_sources)),
        args.write,
    )
