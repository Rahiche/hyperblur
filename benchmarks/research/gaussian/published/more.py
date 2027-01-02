"""Factor VYV5 into stable sections. Close the order-9 gap and stress faster screens."""

import contextlib
import os
import sys
from pathlib import Path

import compare_cpu
import protocol
import score
import validation

METHODS = ("vyv5", "dct9", "lsSmall", "lsFast", "skip8fast", "narrow", "lsStrip")
if __name__ == "__main__":
    d, out = map(Path, sys.argv[1:])
    aux = d / "sections"
    aux.mkdir(exist_ok=True)
    if not (aux / "rivals.dylib").exists():
        os.symlink((d / "sections.dylib").resolve(), aux / "rivals.dylib")
    old = compare_cpu.Rivals.__init__

    def init(obj, _):
        old(obj, aux)

    compare_cpu.Rivals.__init__ = init
    protocol.METHODS["main"] = METHODS
    protocol.TRIALS["main"] = 3
    score.JAVA = ()
    for seed in (21307, 18103):
        with (out / f"more_{seed}.csv").open("w") as f, contextlib.redirect_stdout(f):
            protocol.timed(d, "main", seed)
    with (out / "quality_more.csv").open("w") as f, contextlib.redirect_stdout(f):
        score.score(d, "main")
    with (out / "sections.csv").open("w") as f, contextlib.redirect_stdout(f):
        validation.run(d)
