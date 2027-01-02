"""Probe less conservative final margins. Keep this build separate from the paired challenge."""

import sys
from pathlib import Path

src, r = map(Path, sys.argv[1:])
d = r / "ladder"
d.mkdir(exist_ok=True)
x = (
    (src / "edge/experiment.cpp")
    .read_text()
    .replace(
        '#include "spline.h"',
        '''thread_local int low=-1;
thread_local int more=0;
#include "spline.h"''',
    )
)
(d / "ladder.cpp").write_text(
    x
    + """
extern "C" void setting(int threshold,int more) {
    hb::low=threshold;hb::more=more;
}
"""
)
x = (src / "edge/decide.h").read_text()
a = "    double fineMargin="
b = "                fineMargin=jumpLimit;"
c = "                    if (!near(out, fineMargin)) {"
assert all(x.count(p) == 1 for p in (a, b, c))
x = x.replace(a, "    bool alert=high;\n" + a).replace(
    b, b + "\n                alert=true;"
)
x = x.replace(
    c,
    """                    if(low==-2) fineMargin=0;
                    if(low>=0 && !alert) fineMargin=low*1.e-9;
"""
    + c,
)
x = x.replace('#include "thin.h"', '#include "thin.h"\n#include "guard.h"')
assert x.count("(thin(x,y,c) ?") == 1
x = x.replace("(thin(x,y,c) ?", "((thin(x,y,c) || sampleMore(x,y,c)) ?")
(d / "decide.h").write_text(x)
