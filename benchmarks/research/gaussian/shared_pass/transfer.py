"""Build the second detector into *both* DCT and grid test ABIs."""

import sys
from pathlib import Path

r = Path(sys.argv[1])
d = r / "upgrade"
d.mkdir(exist_ok=True)
for dest, src in [("decide.h", "ladder/decide.h"), ("spline.h", "spline.h")]:
    (d / dest).write_bytes((r / src).read_bytes())
p = d / "spline.h"
p.write_text(
    p.read_text().replace(
        '#include "planar.h"', '#include "planar.h"\n#include "profile.h"'
    )
)
p = d / "decide.h"
p.write_text(
    p.read_text().replace(
        "thin(x,y,c) || sampleMore(x,y,c)",
        "thin(x,y,c) || (more>=3 ? dual->localProfile(x,y,c,more) : sampleMore(x,y,c))",
    )
)
x = (r / "shared.cpp").read_text()
x = x.replace(
    '#include "spline.h"',
    '''thread_local int low=-1;
thread_local int more=1;
#include "spline.h"''',
)
(d / "test.cpp").write_text(
    x
    + """
extern "C" void setting(int threshold,int more) {
    hb::low=threshold;hb::more=more;
}
"""
)
