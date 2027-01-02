"""Provide the unrounded output of the upstream CPU implementations."""

import ctypes as c
import sys
import time
from pathlib import Path

import numpy as np
from compare_cpu import bind
from run_guard import photo


class Native:
    def __init__(self, folder, mode, w=3840, h=2160):
        self.w, self.h = w, h
        ptr, i = c.c_void_p, c.c_int
        self.mode = mode
        if mode == "ass":
            self.lib = c.CDLL(str(folder / "ass14.dylib"))
            self.ass = bind(self.lib, "ass_frame", i, ptr, ptr, i, i, i, c.c_double)
            self.pad = 384
            self.pitch = w
            self.plane = w * h
        else:
            self.lib = c.CDLL(str(folder / "sliding.dylib"), mode=c.RTLD_GLOBAL)
            self.create = bind(self.lib, "newSlide", ptr, i, i, i, i, i)
            self.apply = bind(self.lib, "applySlide", ptr, ptr, ptr)
            self.drop = bind(self.lib, "dropSlide", None, ptr)
            order = int(mode[2:])
            radius, self.pad = (320, 320) if order == 9 else (220, 224)
            self.job = self.create(w, h, order, radius, self.pad)
            self.pitch = w + 2 * self.pad
            self.plane = self.pitch * (h + 2 * self.pad)

    def run(self, src):
        assert src.flags.c_contiguous and src.shape == (self.h, self.w, 4)
        if self.mode == "ass":
            self.img = np.empty((3, self.h, self.w), np.int16)
            code = self.ass(
                src.ctypes.data, self.img.ctypes.data, self.w, self.h, self.pad, 64.0
            )
            if code:
                raise RuntimeError(code)
            return self.img.ctypes.data
        return self.apply(self.job, src.ctypes.data)

    def output(self, p):
        if self.mode == "ass":
            return self.img
        count = 2 * self.plane + (self.h - 1) * self.pitch + self.w
        z = np.ctypeslib.as_array((c.c_float * count).from_address(p))
        return np.lib.stride_tricks.as_strided(
            z, (3, self.h, self.w), (4 * self.plane, 4 * self.pitch, 4)
        )

    def close(self):
        if self.mode != "ass":
            self.drop(self.job)


if __name__ == "__main__":
    r, t = map(Path, sys.argv[1:3])
    mode = sys.argv[3]
    a = Native(r, mode)
    for n in (t / "names").read_text().split():
        im = photo(t, n)
        tic = time.perf_counter()
        v = a.output(a.run(im))
        print(
            mode, n, 1.0e3 * (time.perf_counter() - tic), v.min(), v.max(), flush=True
        )
        v.tofile(r / (mode + "-" + n + ".bin"))
    a.close()
