#include <algorithm>
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <random>
#include <vector>
extern "C" {
void *build(int, int, int, int);
void release(void *);
void run(void *, const uint8_t *, int, uint8_t *, int, double *);
struct Filter;
Filter *make(int, int, int, int, int);
void destroy(Filter *);
void run_filter(Filter *, const uint8_t *, uint8_t *);
}
int main() {
    std::mt19937 gen(24153);
    int plans = 0;
    for (auto [w, h] :
         std::vector<std::pair<int, int>>{{2, 2}, {7, 33}, {129, 47}, {527, 60}, {1021, 43}}) {
        int pitch = 4 * w + 7;
        std::vector<uint8_t> x(pitch * h + 3), y(pitch * h + 3);
        for (int s : {32, 48, 64, 80, 96}) {
            for (auto &c : x)
                c = gen();
            for (int id : {16,18,21,29,32,33,34,35,36,37,43,47,49,51,55,57}) {
                void *q = build(w, h, s, id);
                assert(q);
                for (int rep = 0; rep < 2; rep++) {
                    std::fill(y.begin(), y.end(), 43);
                    run(q, x.data() + 1, pitch, y.data() + 3, pitch, nullptr);
                    for (int j = 0; j < h; j++)
                        for (int k = w * 4; k < pitch; k++)
                            assert(y[j * pitch + k + 3] == 43);
                }
                release(q);
                ++plans;
            }
            for (int id : {1, 2, 3, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 60, 61}) {
                Filter *q = make(w, h, s, id, id >= 60 ? 11 : 5 * s);
                assert(q);
                run_filter(q, x.data(), y.data());
                destroy(q);
                ++plans;
            }
        }
    }
    printf("PASS %d independent plans, including 400 padded misaligned prototypes applied twice.\n",
           plans);
}
