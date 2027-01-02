"""Check narrow source discontinuities after the more accurate evaluations."""

import sys
from pathlib import Path

src, d = map(Path, sys.argv[1:])
d.mkdir(exist_ok=True)
for name in (
    "strip.h",
    "risk.h",
    "spline.h",
    "experiment.cpp",
    "decide.h",
    "coherent.h",
):
    x = (src / name).read_text().replace("id >= 50", "id >= 58")
    if name == "decide.h":
        for a, b in [
            ("strategy==49", "strategy==49 || strategy==53 || strategy==57"),
            ("int gate = 5", '#include "jump.h"\n#include "thin.h"\nint gate = 5'),
            ("const double fineMargin", "double fineMargin"),
            (
                "    if (!strategy ||\n        ((skipCoarse",
                """    // At spacing eight, an unusually strong endpoint may also
    // require escalation from the medium precision query.
    const double jumpLimit=.0008/(4*s);
    const bool extra = strategy>=50 && !high;
    if (!strategy ||
        ((skipCoarse""",
            ),
            (
                "near(out, coarseMargin)",
                "near(out, (extra && s<16) ? std::max(coarseMargin,jumpLimit) : coarseMargin)",
            ),
            (
                "if (!strategy || (near(out, middleMargin) && edgeQueries",
                """bool refine=near(out,middleMargin);
        if (extra && near(out,jumpLimit)){
            const int steep=strategy>=54 ? (thin(x,y,c) ? 512 : 0) : jump(x,y,c);
            if (steep>=16*32){
                refine=true;
                fineMargin=jumpLimit;
            }
        }
        if (!strategy || (refine && edgeQueries""",
            ),
        ]:
            assert a in x, a
            x = x.replace(a, b)
    (d / name).write_text(x)
