"""Second revision. Extra caution at spacing eight, abort dense recovery early."""

import sys
from pathlib import Path

src, d = map(Path, sys.argv[1:])
d.mkdir(exist_ok=True)
for name in ("strip.h", "risk.h", "spline.h", "experiment.cpp", "decide.h"):
    x = (src / name).read_text()
    if name == "experiment.cpp":
        x = x.replace("id >= 42", "id >= 46")
    if name == "decide.h":
        x = x.replace("strategy==41", "strategy==41 || strategy==45")
        x = x.replace(
            "    } else if (i >= 16)",
            """        if(i>=42 && s==8) contrast=384.f/(4*s);
    } else if (i >= 16)""",
        )
        x = x.replace(
            "        if(std::abs(v-std::round(v))",
            """        if(strategy>=42 && s==8) gain=std::max(gain,.375);
        if(std::abs(v-std::round(v))""",
        )
        x = x.replace(
            "            edgeQueries++;",
            """            edgeQueries++;
            // Stop sparse work if even the expensive queries are locally dense.
            if(strategy>=42 && edgeQueries%64==0 && edgeQueries*512 > (y+8)*w) {
                budget=0;
                return;
            }""",
        )
    (d / name).write_text(x)
