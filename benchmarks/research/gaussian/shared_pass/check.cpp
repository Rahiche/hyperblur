#include <algorithm>
#include <array>
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <random>
#include <vector>
extern "C" {
#ifdef UPGRADE
void setting(int, int);
#endif
int dct(const uint8_t *, uint8_t *, int, int, int, int, int, int, double, int *,
        double *);
int grid(const uint8_t *, uint8_t *, int, int, int, int, int, int *);
void finish_external(const uint8_t *, uint8_t *, int, int, int, int,
                     const void *, int, int, double, int, int *);
}
int main() {
#ifdef UPGRADE
  std::puts("profile guard");
  setting(-1, 12);
#else
  std::puts("original guard");
#endif
  std::mt19937 rng(325818);
  for (int w : {13, 128, 311, 641}) {
    int h = w + 12;
    std::vector<uint8_t> x(w * h * 4), y(x.size());
    for (auto &a : x)
      a = uint8_t(rng());
    for (int j = 3; j < w * h * 4; j += 4)
      x[j] = 255;
    std::vector<float> f(3 * w * h);
    std::vector<int16_t> g(3 * w * h);
    std::vector<double> real(3 * w * h);
    for (int i = 0; i < 3 * w * h; i++) {
      f[i] = (rng() % 65536) / 65536.f;
      g[i] = rng() % 16384;
    }
    std::array<int, 5> st{};
    for (int s : {32, 48, 64, 80, 96}) {
      for (int k = 6; k <= 10; k++)
        for (int strategy : {0, 55, 57}) {
          int ret = dct(x.data(), y.data(), w, h, s, k, 5 * s, strategy, 0,
                        st.data(), real.data());
          assert(!ret);
        }
      finish_external(x.data(), y.data(), w, h, s, 0, f.data(), w, w * h, 0, 0,
                      st.data());
      finish_external(x.data(), y.data(), w, h, s, 1, g.data(), w, w * h, .09,
                      1, st.data());
    }
    for (int k : {0, 11, 27, 110, 127}) {
      int ret = grid(x.data(), y.data(), w, h, 64, k, 55, st.data());
      assert(!ret);
    }
    std::printf("%d x %d passed\n", w, h);
  }
}
