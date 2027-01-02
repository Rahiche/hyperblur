"""Precision study using the public C ABI and the previous competitor adapters."""

import ctypes as ct

from policy import frozen, menu
from compete import Current
from run import bind
from study import H, W, check


class Precision(Current):
    def __init__(self, build, choices):
        super().__init__(build, choices)
        p, i = ct.c_void_p, ct.c_int
        create = bind(
            self.hb, "hyperblur_plan_create_ex", i, i, i, ct.c_double, i, ct.POINTER(p)
        )
        backend = bind(self.hb, "hyperblur_plan_backend", ct.c_char_p, p)
        self.modes["precise"] = {}
        for s in self.plans:
            plan = p()
            check(create(W, H, s, 3, ct.byref(plan)) == 0, "Create precise")
            check(backend(plan) == b"precise-avx2-fma", "Precision backend")
            self.modes["precise"][s] = plan

    def close(self):
        for plan in self.modes["precise"].values():
            self.destroy(plan)
        super().close()


if __name__ in ("__main__", "__mp_main__"):
    # run.sh generates this copy in the build directory to retain all
    # significant digits of the quality metrics, even in spawned workers.
    import bench_exact

    bench_exact.Bench = Precision
    bench_exact.menu = menu
    bench_exact.select = frozen
    if __name__ == "__main__":
        bench_exact.main()
