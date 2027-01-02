"""Frozen decoded-pixel lineup. Keep all grids, even calibration misses."""

import sys
from pathlib import Path

PHOTOS = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(PHOTOS), str(PHOTOS / "contenders")]
from selection import SIGMAS, menu


def lineup(s):
    extra = ["throughput", "fitted", "blender-native"]
    extra.append(("m8", "m16", "m16", "m32", "m32")[SIGMAS.index(s)])
    if s == 48:
        extra.append("q8")
    return menu(s) + extra


def frozen(cal=None, edges=None):
    return {str(s): lineup(s) for s in SIGMAS}


def compact(s):
    return [n for n in lineup(s) if n in ("hb", "throughput") or n.startswith("area")]
