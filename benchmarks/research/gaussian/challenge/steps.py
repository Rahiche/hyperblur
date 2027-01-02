"""Run the unchanged parent study's edge-width and 32-phase comb protocol."""

import sys
from pathlib import Path

import quality

from measure import SHORT, Apps

if __name__ == "__main__":
    apps = Apps(Path(sys.argv[1]))
    quality.CORE = SHORT
    apps.bind = apps.job
    quality.steps(apps)
