"""Run the decoded contender protocol with all three current C ABI modes."""

import ctypes as ct

from lineup import frozen, lineup
import bench
from run import bind, cv, np
from study import H, W, check


class Current(bench.Bench):
    def __init__(self, build, choices):
        super().__init__(build, choices)
        p, i = ct.c_void_p, ct.c_int
        create = bind(
            self.hb, "hyperblur_plan_create_ex", i, i, i, ct.c_double, i, ct.POINTER(p)
        )
        backend = bind(self.hb, "hyperblur_plan_backend", ct.c_char_p, p)
        self.modes = {"hb": self.plans, "throughput": {}, "fitted": {}}
        for s in self.plans:
            check(backend(self.plans[s]) == b"area-avx2-fma", "Default backend")
            for mode, key, want in [
                (1, "throughput", b"area-avx2-fma"),
                (2, "fitted", b"fitted"),
            ]:
                plan = p()
                check(create(W, H, s, mode, ct.byref(plan)) == 0, "Create")
                check(backend(plan) == want, "Mode backend")
                self.modes[key][s] = plan
        self.normalize = bind(
            ct.CDLL(str((build / "normalize.so").resolve())),
            "normalize4",
            None,
            p,
            p,
            i,
        )
        self.blender = bind(
            ct.CDLL(str((build / "blender/blender.so").resolve())),
            "blender",
            None,
            p,
            p,
            i,
            i,
            ct.c_float,
        )
        self.fin = np.empty((H, W, 4), np.float32)
        self.fout = np.empty_like(self.fin)
        test = np.arange(H * W * 4, dtype=np.uint8)
        self.normalize(test.ctypes.data, self.fin.ctypes.data, test.size)
        check(
            np.array_equal(self.fin.ravel(), test.astype(np.float32) / 255),
            "Conversion",
        )

    def apply_one(self, s, name, extract=True):
        if name in self.modes:
            self.plans = self.modes[name]
            name = "hb"
        if name != "blender-native":
            return super().apply_one(s, name, extract)
        start = bench.TICK()
        self.normalize(self.src.ctypes.data, self.fin.ctypes.data, self.src.size)
        self.blender(self.fin.ctypes.data, self.fout.ctypes.data, W, H, s)
        cv.convertScaleAbs(self.fout, dst=self.dst, alpha=255)
        elapsed = (bench.TICK() - start) / 1e6
        check(elapsed > 0 and self.dst.shape == self.src.shape, "Blender output")
        return elapsed, self.dst

    def close(self):
        self.plans = self.modes["hb"]
        for key in ("throughput", "fitted"):
            for ptr in self.modes[key].values():
                self.destroy(ptr)
        super().close()


# Spawn imports this entry point in every worker. Leave the historical
# contender module on disk unchanged, including the trial and scoring code.
bench.Bench = Current
bench.menu = lineup
bench.select = frozen

if __name__ == "__main__":
    bench.main()
