"""Keep the exact same repair code as the signed-off experiment."""

import sys
from pathlib import Path

t, r = map(Path, sys.argv[1:])
p = t / "edge"
x = (p / "experiment.cpp").read_text()
assert x.count("    Experiment(int W") == 1
x = x.replace("    Experiment(int W", '#include "attach.h"\n    Experiment(int W')
x = x.replace(
    '#include "spline.h"', 'thread_local int sharedOrder=0;\n#include "spline.h"'
)
y = (p / "spline.h").read_text()
assert (
    y.count("    void blur8(const Kernels") == 1
    and y.count("        cascade(temp.data(), px8);") == 1
)
y = y.replace(
    "    void blur8(const Kernels",
    '    #include "grid.h"\n    void blur8(const Kernels',
)
y = y.replace(
    "        cascade(temp.data(), px8);",
    "        cascade(temp.data(), px8);\n        if(sharedOrder){reduced(out,kx,ky);return;}",
)
(r / "spline.h").write_text(y)
(r / "shared.cpp").write_text(
    x
    + """
extern "C" void finish_external(const uint8_t *src,uint8_t *dst,int w,int h,int s,
                    int kind,const void *raw,int pitch,int plane,double forced,int lift,int *stats) {
    auto a=static_cast<hb::Experiment*>(build(w,h,s,55));
    a->beginExternal(src);
    if(lift) a->liftFirst(3*w*h);
    if(kind==1) a->consume((const int16_t*)raw,pitch,plane,dst,forced);
    else a->consume((const float*)raw,pitch,plane,dst,forced);
    a->stats(stats);
    if(lift) stats[3]+=3*w*h;
    release(a);
}
#include "dct.h"
extern "C" int grid(const uint8_t *src,uint8_t *dst,int w,int h,int s,int k,int strategy,int* st){
    if(s!=64)return 1;
    hb::sharedOrder=k;
    auto a=build(w,h,s,strategy);
    if(!a){hb::sharedOrder=0;return 1;}
    run(a,src,w*4,dst,w*4,nullptr);
    counters(a,st);
    release(a);
    hb::sharedOrder=0;
    return 0;
}
"""
)
