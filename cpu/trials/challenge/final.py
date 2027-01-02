import sys
from pathlib import Path
a=Path(sys.argv[1])
p=(a/'new.cpp').read_text()
i=p.index('    const int kd=1<<15')
j=p.index('    if (id < 0',i)
p=p[:i]+'''    constexpr int kd=1<<15,query=1<<16,both=1<<17,projY=1<<18,quick=1<<19,pair=1<<20,center=1<<21,
        source=1<<22,rim=1<<23,fit=1<<25,sym=1<<26,balance=1<<28,prog=1<<29,lt=1<<30;
    const int pre=stream|query|gate, edge=pre|vectorEdge|thin;
    const int packed=(main^screen)|gate|bare;
    const int light=packed|quick;
    const int bothSym=pre|both|bare|fit|sym|pair|center;
    const int balanced=bothSym|balance;
    const int full=light|pair|center;
    const int again=s>=32?(1<<27):0;
    // Keep the list aligned with NEW in run.py.
    const int options[] = {
       edge|kd,edge,edge|projY,edge|both,pre|both|bare,
       pre|projY|bare|source, pre|both|bare|fit, pre|both|bare|fit|sym,
       bothSym, balanced, balanced|three|rim, balanced|prog|three|rim,
       pre|projY|bare|fit|sym|pair|center, pre|projY|bare|fit|sym|pair|center|three,
       packed,light,light|pair,full,full|rim,full|again,full|again|lt,
       full|again|lt|rim,full|again|three|rim,light|again|lt|rim,
       pre|bare|fit|sym|pair|center,balanced|rim,full|three|rim,
       pre|projY|bare|fit|sym|pair|center|rim,pre|kd|bare|sym|pair|center};
''' +p[j:]
p=p.replace('q(W, H, sigma,flags&QUICK)','q(W, H, sigma,flags&QUICK,flags&PROJECT_BOTH,(flags&PAIR)&&sigma==64)')
p=p.replace('if(!(flags&QUICK))init();','if(!(flags&(QUICK|SYMPROJ))&&(flags&1))init();')
(a/'new.cpp').write_text(p)
p=(a/'lite.cpp').read_text().replace('double sigma, bool lean)','double sigma, bool lean, bool both, bool skipX)').replace('blur_x(lean?', 'blur_x((lean||both)?').replace('    for (int i = 0; i < w; ++i)\n        expand_x.push','    if(!skipX)for (int i = 0; i < w; ++i)\n        expand_x.push')
(a/'lite.cpp').write_text(p)
p=(a/'lite.h').read_text().replace('bool lean=false);','bool lean=false, bool both=false, bool skipX=false);')
(a/'lite.h').write_text(p)
