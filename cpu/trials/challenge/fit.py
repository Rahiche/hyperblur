import sys
from pathlib import Path
a=Path(sys.argv[1])
p=(a/'new.cpp').read_text().replace('if(mode&QUERY)prepare(sigma);','if(mode&QUERY)prepare(sigma);if(mode&FIT)refit();')
p=p.replace('            if (mode & 1)\n                project','            if(mode&SYMPROJ)symProject(src,ss);else if (mode & 1)\n                project')
p=p.replace('        stream | vectorEdge,','''        pre|both|bare|(1<<25),pre|both|bare|(1<<25)|(1<<26),pre|both|bare|(1<<25)|(1<<26)|pair|center,pre|both|bare|(1<<25)|(1<<26)|pair|center|(1<<22),
        pre|projY|bare|(1<<25),pre|projY|bare|(1<<25)|(1<<26)|pair|center,pre|bare|(1<<25)|(1<<26)|pair|center,
        stream | vectorEdge,''').replace('id >= 15','id >= 22')
(a/'new.cpp').write_text(p)
