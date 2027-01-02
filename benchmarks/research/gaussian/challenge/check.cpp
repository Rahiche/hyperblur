#include "hyperblur.h"
#include <array>
#include <cassert>
#include <random>
#include <vector>
#include <cstdio>
extern "C" {
void *build(int, int, int, int);
void release(void *);
void run(void *, const uint8_t *, int, uint8_t *, int, double *);
}
int main() {
    int count = 0;
    std::mt19937 rand(415);
    for (auto [w, h] : std::array<std::pair<int, int>, 7>{
             {{2, 2}, {5, 3}, {31, 34}, {67, 157}, {256, 65}, {481, 321}, {527, 249}}}) {
        int p = w * 4 + 17, ds = p + 4;
        std::vector<uint8_t> x(h * p + 1), y(h * ds + 3), base(h * ds + 3);
        for (int sig : {16, 32, 48, 64, 80, 96}) {
            for (auto &v : x)
                v = rand();
            hyperblur_plan *b = nullptr;
            assert(!hyperblur_plan_create_ex(w, h, sig, HYPERBLUR_PRECISE, &b));
            assert(!hyperblur_apply(b, x.data() + 1, p, base.data() + 3, ds));
            hyperblur_plan_destroy(b);
            for (int id = 0; id < 29; id++) {
                auto q = build(w, h, sig, id);
                assert(q);
                for (int it = 0; it < 2; it++) {
                    std::fill(y.begin(), y.end(), 49);
                    run(q, x.data() + 1, p, y.data() + 3, ds, nullptr);
                    for (int j = 0; j < h; j++)
                        for (int i = 0; i < ds; i++) {
                            int t = 3 + j * ds + i;
                            if (i >= 4 * w)
                                assert(y[t] == 49);
                            else
                                assert(std::abs(int(base[t]) - y[t]) <= 1);
                        }
                }
                release(q);
                count++;
            }
        }
    }
    printf("PASS %d plans, two calls each, misaligned padded disjoint buffers.\n", count);
}
