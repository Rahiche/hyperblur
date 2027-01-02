// SPDX-License-Identifier: MIT
#include "hyperblur.h"
#include <array>
#include <cassert>
#include <cstdio>
#include <random>
#include <vector>
#include <algorithm>

extern "C" {
void *build(int, int, int, int);
void release(void *);
void run(void *, const uint8_t *, int, uint8_t *, int, double *);
}
int main() {
    std::mt19937 rng(378);
    int checked = 0;
    for (int s : {16, 32, 48, 64, 80, 96})
        for (auto [w, h] : std::array<std::pair<int, int>, 9>{{{2, 2},
                                                               {3, 6},
                                                               {18, 3},
                                                               {64, 15},
                                                               {71, 48},
                                                               {129, 124},
                                                               {256, 63},
                                                               {384, 255},
                                                               {769, 513}}}) {
            int ss = 4 * w + 13, ds = 4 * w + 19;
            std::vector<uint8_t> x(ss * h + 2), z, y(ds * h + 5), base(y);
            for (auto &v : x)
                v = rng();
            hyperblur_plan *p = nullptr;
            assert(!hyperblur_plan_create_ex(w, h, s, HYPERBLUR_PRECISE, &p));
            assert(!hyperblur_apply(p, x.data() + 1, ss, base.data() + 3, ds));
            hyperblur_plan_destroy(p);
            for (int m = 0; m < 13; m++) {
                void *q = build(w, h, s, m);
                assert(q);
                z = x;
                std::fill(y.begin(), y.end(), 82);
                run(q, x.data() + 1, ss, y.data() + 3, ds, nullptr);
                run(q, z.data() + 1, ss, z.data() + 1, ss, nullptr);
                release(q);
                for (int j = 0; j < h; j++) {
                    for (int i = 0; i < ss; i++) {
                        if (i < 4 * w) {
                            assert(y[j * ds + 3 + i] == z[j * ss + 1 + i]);
                            int d = std::abs(int(y[j * ds + 3 + i]) - int(base[j * ds + 3 + i]));
                            assert(d <= 1);
                            if (m == 0 && w % 8 == 0)
                                assert(d == 0);
                        } else
                            assert(x[j * ss + 1 + i] == z[j * ss + 1 + i]);
                    }
                    for (int i = w * 4; i < ds; i++)
                        assert(y[j * ds + 3 + i] == 82);
                }
                checked++;
            }
        }
    std::printf(
        "PASS %d method-size-strength cases, padded misaligned disjoint and in-place buffers\n",
        checked);
}
