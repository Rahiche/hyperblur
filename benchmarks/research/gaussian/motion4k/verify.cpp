#include <cassert>
#include <cstdint>
#include <cstdio>
#include <limits>
#include <random>
#include <vector>
extern "C" int cascade(const uint8_t *, uint8_t *, int, int, double, int, int,
                       int, int);
int main() {
  std::mt19937 rng(17513);
  int calls = 0;
  for (int w : {32, 144, 1920, 3840}) {
    int h = w == 3840 ? 2160 : w == 1920 ? 1080 : 47;
    std::vector<uint8_t> x(w * h * 4, 255), y(x.size()), z(x.size());
    auto run = [&](int t, int g, int u, int v, uint8_t *dest) {
      assert(!cascade(x.data(), dest, w, h, 64, t, g, u, v));
      ++calls;
    };
    for (int v : {0, 1, 2}) {
      run(4, 16, -8, v, y.data());
      assert(x == y);
    }
    for (size_t i = 0; i < x.size(); i++)
      if (i % 4 != 3)
        x[i] = rng() % 256;
    for (int t : {2, 4})
      for (int g : {4, 8, 16})
        for (int u : {-8, 8, -4, 16}) {
          run(t, g, u, 0, y.data());
          for (size_t i = 3; i < x.size(); i += 4)
            assert(y[i] == 255);
          run(t, g, u, 1, z.data());
          assert(y == z);
          if (g == 16 && u == -8) {
            run(t, g, u, 30, z.data());
            assert(y == z);
            run(t, g, u, 2, y.data());
            run(t, g, u, 32, z.data());
            assert(y == z);
          } else if (g == 16)
            run(t, g, u, 2, y.data());
        }
    for (int k : {0, 1}) {
      run(4, 16, -8, 2 * k, y.data());
      for (int v : {3, 5, 33, 35}) {
        run(4, 16, -8, v + k, z.data());
        assert(y == z);
      }
    }
    assert(cascade(x.data(), y.data(), w, h, 64, 4, 0, 0, 0));
    assert(cascade(x.data(), y.data(), w, h,
                   std::numeric_limits<double>::quiet_NaN(), 4, 16, -8, 0));
  }
  printf("%d calls passed. Invalid settings rejected.\n", calls);
}
