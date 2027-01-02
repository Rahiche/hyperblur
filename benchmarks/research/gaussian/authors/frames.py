import os
import sys
from pathlib import Path

from inputs import NAMES, photo

target, source = (Path(p).resolve() for p in sys.argv[1:])
os.chdir("../published")
(target / "names").write_text("\n".join(NAMES) + "\n")
for name in NAMES:
    photo(source, name).tofile(target / (name + ".rgba"))
