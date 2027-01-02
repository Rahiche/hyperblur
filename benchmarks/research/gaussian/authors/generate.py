"""Build only in scratch. Keep the previously measured sources frozen."""

import sys
from pathlib import Path

base, target = map(Path, sys.argv[1:])
target.mkdir(exist_ok=True)
p = Path("../published")


def edit(file, edits):
    text = file.read_text()
    for a, b in edits:
        assert a in text, a
        text = text.replace(a, b)
    (target / file.name).write_text(text)


edit(
    base / "spline.h",
    [
        (
            '#include "strip.h"',
            '#include "strip.h"\n#include "risk.h"\n#include "coherent.h"',
        )
    ],
)
edit(
    base / "experiment.cpp",
    [
        ("id >= 16", "id >= 32"),
        ("budget = w * h / 512 + 120;", "budget = w * h / 192 + 160;"),
        ("w * h / 512 + 120 - budget", "w * h / 192 + 160 - budget"),
        (
            "if (gate == 3)",
            "if (gate == 17)\n                    packMany<4, true, 8>(dst, ds);\n                else if (gate == 3)",
        ),
        (
            "finalize(dst, ds, edge, mode);",
            """if (strategy>=16) {
            if (strategy>=24) dual->coherence(contrast); else if (strategy>16) dual->assess(contrast);
            gate = strategy==16 || dual->anyRisk ? 17 : 5;
        }
        finalize(dst, ds, edge, mode);""",
        ),
    ],
)
edit(
    p / "decide.h",
    [
        ("int strategy = 0;", "int strategy = 0;\nfloat contrast=0;\nint warnings=0;"),
        (
            "strategy = i;",
            """strategy = i;
    if (i >= 16) {
        const float factor[]={0,2400,2048,1600,1280,960,640,320};
        contrast=factor[i>=24 ? i-24 : i-16]/(4*s);
    }""",
        ),
        (
            "    budget--;",
            """    bool high = strategy==16 || (strategy>16 && dual->risky(col/4,y,col%4,contrast));
    if(!high && strategy>=16 && std::abs(v - std::round(v)) < .5f-5.f/65536.f) return;
    if (high) ++warnings;
    budget--;
    const double coarseMargin=high ? (s>=16 ? 154.e-6 : 150.e-6) : margin;
    const double middleMargin=high ? (s>=16 ? 76.e-6 : 150.e-6) : inner;
    const double fineMargin=high ? 1.95e-3/(4*s) : (strategy==14||strategy==15 ? .5e-6 : 1.5e-6);""",
        ),
        ("near(out, margin)", "near(out, coarseMargin)"),
        ("near(out, inner)", "near(out, middleMargin)"),
        ("strategy >= 14 ? .5e-6 : 1.5e-6", "fineMargin"),
        ("w * h / 2048 + 120", "w * h / 384 + 160"),
        ("w * h / 8192 + 30", "w * h / 384 + 160"),
    ],
)
f = target / "experiment.cpp"
edit(
    f,
    [
        (
            "p[4] = (mode & (4096 | 1024)) && budget == 0;",
            """p[4] = (budget == 0 || directCount>=w*h/384+160 || edgeQueries>=w*h/384+160) ? -1 : warnings;""",
        ),
        ("trace.clear();", "trace.clear(); warnings = 0;"),
    ],
)
