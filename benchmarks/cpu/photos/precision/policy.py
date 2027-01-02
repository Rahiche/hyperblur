"""Frozen methods for the precision study, independent of evaluation scores."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "rematch"))
from lineup import SIGMAS, lineup


def menu(sigma):
    return lineup(sigma) + ["precise"]


def frozen(cal=None, edges=None):
    return {str(s): menu(s) for s in SIGMAS}
