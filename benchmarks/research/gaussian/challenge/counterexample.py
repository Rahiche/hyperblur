"""Reuse the sign witness from the parent without changing its implementation."""

import contextlib
import io
import sys
from pathlib import Path

import envelope

from run import Apps


def run(d):
    apps = Apps(d)
    remap = {
        "dual": "balanced3",
        "guard": "rim",
        "guard3": "tier3",
        "precise": "precise",
    }
    apps.bind = lambda name, *args: apps.job(remap[name], *args)
    s = io.StringIO()
    with contextlib.redirect_stdout(s):
        envelope.run(apps, True)
    header, rows = s.getvalue().split("\n", 1)
    print(",".join(remap.get(c, c) for c in header.split(",")))
    print(rows, end="")


if __name__ == "__main__":
    run(Path(sys.argv[1]))
