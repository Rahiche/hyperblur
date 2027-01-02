#include <cassert>
#include <cstdint>
#include <cstdio>
#include <random>
#include <vector>
extern "C" int test_filter(const uint8_t *, uint8_t *, int, int, double, int,
                           int);
extern "C" int direct(const uint8_t *, uint8_t *, int, int, double, int, int);
int main() {
  std::mt19937 rng(942879);
  int calls = 0;
  for (int w : {32, 112, 640, 1920, 3840}) {
    int h = w == 3840 ? 2160 : w == 1920 ? 1080 : w == 32 ? 35 : w - 5;
    std::vector<uint8_t> x(4 * w * h), y(x.size()), z(x.size());
    for (int pattern : {0, 1}) {
      for (int i = 0; i < w * h; i++) {
        for (int j = 0; j < 3; j++)
          x[i * 4 + j] = pattern ? uint8_t(rng()) : 37 + j * 109;
        x[i * 4 + 3] = 255;
      }
      for (int mode : {0, 32, 35, 54, 100, 132, 154, 200, 201}) {
        auto f = mode >= 200 ? direct : test_filter;
        double s = w == 1920 ? 32
                             : (w == 3840  ? 64
                                : w == 640 ? 40
                                : w == 112 ? 96
                                           : 24);
        assert(!f(x.data(), y.data(), w, h, s, mode, 1));
        assert(!f(x.data(), z.data(), w, h, s, mode, 4));
        assert(y == z);
        if (!pattern)
          assert(x == y);
        for (int i = 3; i < 4 * h * w; i += 4)
          assert(y[i] == 255);
        calls += 2;
      }
    }
  }
  printf("%d calls passed: identical one- and four-task bytes, constant and "
         "alpha checks.\n",
         calls);
}
