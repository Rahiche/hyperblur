"""Add a scale-free oscillation criterion without losing the existing absolute test."""

import sys
from pathlib import Path

src, d = map(Path, sys.argv[1:])
d.mkdir(exist_ok=True)
for name in ("strip.h", "risk.h", "spline.h", "experiment.cpp", "decide.h"):
    x = (src / name).read_text().replace("id >= 46", "id >= 50")
    if name == "decide.h":
        x = x.replace("strategy==45", "strategy==45 || strategy==49")
    (d / name).write_text(x)
x = Path("coherent.h").read_text()
for a, b in [
    ("V4 x[24],y[24];", "V4 x[24],y[24],variance;"),
    (
        "auto &out=profiles[i*ty+j];",
        "auto &out=profiles[i*ty+j];\n        V4 squares={},total={};",
    ),
    (
        "out.y[q]+=pixel;",
        "squares=vfmaq_f32(squares,pixel,pixel);\n                out.y[q]+=pixel;",
    ),
    (
        "out.x[r]=sum;\n        }",
        """out.x[r]=sum;
            total+=sum;
        }
        float inv=1.f/(n*n);
        V4 avg=total*inv;
        out.variance=vmaxq_f32(V4{},squares*inv-avg*avg);""",
    ),
    (
        "auto score=profiles[i].x[0];",
        """auto score=profiles[i].x[0];
        V4 noise={};
        int x=i/ty,y=i%ty;
        for(int r=-1;r<=1;r++)for(int q=-1;q<=1;q++) noise+=block(x+r,y+q).variance;
        auto relative=vcgeq_f32(score*score,noise*.09f+vdupq_n_f32(.81f));
        score=vmaxq_f32(score,vbslq_f32(relative,vdupq_n_f32(1440.f/sigma),V4{}));""",
    ),
]:
    assert a in x
    x = x.replace(a, b)
(d / "coherent.h").write_text(x)
