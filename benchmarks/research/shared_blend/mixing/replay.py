"""Check numerical tables against a new run. No files are written."""

import csv
import os
import subprocess
import sys
from io import StringIO
from math import isclose
from pathlib import Path

here = Path(__file__).resolve().parent
env = dict(
    os.environ,
    OPENBLAS_NUM_THREADS="1",
    VECLIB_MAXIMUM_THREADS="1",
    OMP_NUM_THREADS="1",
)


def run(script):
    r = subprocess.run(
        [sys.executable, "-B", str(here / (script + ".py"))],
        check=False,
        text=True,
        capture_output=True,
        env=env,
    )
    if r.stderr:
        print(r.stderr.strip(), flush=True)
    r.check_returncode()
    return r.stdout


def compare(script, reference, strict=False):
    data = run(script)
    saved = (here / reference).read_text()
    if strict:
        assert data == saved, script
    rows = list(csv.reader(StringIO(data)))
    for measured, prior in zip(rows, csv.reader(StringIO(saved)), strict=True):
        for a, b in zip(measured, prior, strict=True):
            if a != b:
                assert isclose(float(a), float(b), rel_tol=1e-8, abs_tol=1e-9), (
                    script,
                    a,
                    b,
                )
    print("PASS", reference, len(rows) - 1, "rows", flush=True)


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Run without -O")
    compare("local", "local.csv", True)
    compare("mixbound", "certificate.csv", True)
    if "--exact" not in sys.argv:
        compare("attack", "attack.csv")
        compare("transfer", "transfer.csv")
        if run("generate") == (here / "witnesses.json").read_text():
            print("PASS regenerated the same rational witnesses")
        else:
            print(
                "Different LP solutions. The exact checks apply to the supplied witnesses."
            )
