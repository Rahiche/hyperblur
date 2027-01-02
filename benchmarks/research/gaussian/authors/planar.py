"""Private specializations of the same corrected detector. See guard.sh."""

import sys
from pathlib import Path

parent, d = map(Path, sys.argv[1:])
d.mkdir(exist_ok=True)


def change(f, name, *edits):
    x = f.read_text()
    for a, b in edits:
        assert a in x, a
        x = x.replace(a, b)
    (d / name).write_text(x)


change(
    parent / "spline.h",
    "spline.h",
    ('#include "strip.h"', '#include "planar.h"\n#include "strip.h"'),
)
change(
    Path("../published/strip.h"),
    "strip.h",
    (
        "make(b, y, ny);",
        "make(b, y, ny);\n        if(integer.n) return 128+integer.dot(a,b,c,py,true)/16777216.;",
    ),
)
change(
    Path("risk.h"),
    "risk.h",
    (
        "bool risky(int x,int y,int c,float threshold)",
        "float riskAt(int x,int y,int c)",
    ),
    ("region(i,j+5)})>=threshold;", "region(i,j+5)});"),
)
change(
    parent / "experiment.cpp",
    "experiment.cpp",
    (
        "if (strategy>=16) {\n            if (strategy>=24)",
        """if (strategy>=32) {
            dual->splitGrids();
            if (strategy>=35 && (strategy&1)) dual->coherence(contrast);
            else if(strategy>32) dual->assess(contrast);
            gate = dual->anyRisk ? 17 : 5;
        } else if (strategy>=16) {
            if (strategy>=24)""",
    ),
    ("id >= 32", "id >= 42"),
)
change(
    parent / "decide.h",
    "decide.h",
    ("if (strategy == 12) {", "if (strategy == 12 || strategy==41) {"),
    (
        "if (i >= 16) {",
        """if (i >= 32) {
        contrast=(i==33 ? 2048.f : (i==38 || i==39 || (s==8 && i>=36) ? 640.f : 960.f))/(4*s);
    } else if (i >= 16) {""",
    ),
    (
        "bool high = strategy==16 || (strategy>16 && dual->risky(col/4,y,col%4,contrast));",
        """float score=dual->riskAt(col/4,y,col%4);
    bool high = strategy==16 || (strategy>16 && strategy!=32 && score>=contrast);
    double gain=1;
    if(high && strategy>=36){
        gain=std::min(1.,double(score)*(4*s)/3600.);
        if(std::abs(v-std::round(v)) < .5-std::max(5.,17*gain)/65536.) return;
    }""",
    ),
    ("154.e-6 : 150.e-6) : margin;", "154.e-6 : 150.e-6)*gain : margin;"),
    ("76.e-6 : 150.e-6) : inner;", "76.e-6 : 150.e-6)*gain : inner;"),
    ("1.95e-3/(4*s)", "gain*1.95e-3/(4*s)"),
    (
        "0 : dual->eval(x, y, c, e, true);",
        "0 : strategy>=32 ? dual->planarQuery(x,y,c,false) : dual->eval(x, y, c, e, true);",
    ),
    (
        "out = dual->eval(x, y, c, e, true, true);",
        "out = strategy>=32 ? dual->planarQuery(x,y,c,true) : dual->eval(x, y, c, e, true, true);",
    ),
)
