// Full 4K, same sigma-64 filter and fit16 drawing path as blur_cpu.cpp.
#define HB_CPU_LIBRARY
#include "blur_cpu.cpp"

namespace {
constexpr int W = 3840, H = 2160;
constexpr int phase[] = {0, 1, 2, 1};
volatile unsigned sink = 0;
// A normalized tile sum is an exact multiple of 1/1024. The running
// difference stays below 2^20 integer units in every channel.
#if !defined(__x86_64__) && !defined(HB_SCALAR_COLUMNS)
template <int width> inline Color columnStrip(const Pixel *p) {
  // At most 32*16/2 byte contributions per lane. No overreads.
  uint16x8_t a = {}, b = {};
  for (int j = 0; j < 32; j++) {
    auto row = reinterpret_cast<const uint8_t *>(p + j * W);
    for (int i = 0; i < width * 4; i += 16) {
      auto v = vld1q_u8(row + i);
      a = vaddw_u8(a, vget_low_u8(v));
      b = vaddw_high_u8(b, v);
    }
  }
  return collapse(a + b, 1.f / 1024);
}
#endif
inline Color strip(const Pixel *p, int n, bool upright) {
  Color sum = {};
#if !defined(__x86_64__)
#if !defined(HB_SCALAR_COLUMNS)
  if (!upright) {
    switch (n) {
    case 1: {
      Color a = {}, b = {}, c = {}, d = {};
      for (int j = 0; j < 32; j += 4) {
        a += load(p[j * W]);
        b += load(p[(j + 1) * W]);
        c += load(p[(j + 2) * W]);
        d += load(p[(j + 3) * W]);
      }
      return (a + b + c + d) * (1.f / 1024);
    }
    case 4:
      return columnStrip<4>(p);
    case 8:
      return columnStrip<8>(p);
    case 16:
      return columnStrip<16>(p);
    }
  }
#endif
  if (upright) {
    uint16x8_t a = {}, b = {};
    for (int j = 0; j < n; j++) {
      auto row = reinterpret_cast<const uint8_t *>(p + W * j);
      for (int x = 0; x < 128; x += 16) {
        auto v = vld1q_u8(row + x);
        a = vaddw_u8(a, vget_low_u8(v));
        b = vaddw_high_u8(b, v);
      }
    }
    return collapse(a + b, 1.f / 1024);
  }
#endif
  int width = upright ? 32 : n, height = upright ? n : 32;
  for (int j = 0; j < height; j++) {
    for (int i = 0; i < width; i++)
      sum += load(p[j * W + i]);
  }
  return sum * (1.f / 1024);
}

struct Rolling {
  Pipeline p{W, H};
  Row next = Row(p.tiles.size());
  void update(const Pixel *src, int d, bool upright) {
    int cell = d > 16 ? 1 : d < -16 ? -1 : 0;
    int delta = d - 32 * cell, n = std::abs(delta);
    int stride = upright ? p.nx : 1;
    int extent = upright ? H / S : W / S;
    // Independent clamped guard cells and partial last block.
    for (int j = 0; j < p.ny; j++)
      for (int i = 0; i < p.nx; i++) {
        int x = (i - 2) * S, y = (j - 2) * S;
        if (x < 0 || x >= W || y < 0 || y + S > H)
          next[j * p.nx + i] = p.border(src, x, y, dense, p.offsets[0][0]);
      }
    for (int line = 0; line < (upright ? W / S : H / S); line++) {
      Color prev = {};
      for (int k = 0; k < extent; k++) {
        int axis = delta > 0 ? k : extent - 1 - k;
        int x = upright ? line : axis, y = upright ? axis : line;
        int key = (y + 2) * p.nx + x + 2;
        auto block = src + (y * W + x) * 32;
        auto v = strip(block + (delta > 0 ? 32 - n : 0) * (upright ? W : 1), n,
                       upright);
        next[key] = k == 0 ? denseTile(block, W)
                           : p.tiles[key + stride * cell] + v - prev;
        prev = v;
      }
    }
    p.tiles.swap(next);
  }
};
void study(int step, bool upright) {
  Rolling rolling;
  Pipeline reference(W, H);
  Image source[4], out(W * H), ref(W * H);
  for (int f = 0; f < 4; f++) {
    source[f].resize(W * H);
    for (int y = 0; y < H; y++)
      for (int x = 0; x < W; x++) {
        uint32_t u = x + (upright ? 0 : phase[f] * step),
                 v = y + (upright ? phase[f] * step : 0);
        uint32_t s =
            (u * 1287381u + v * 17357u) ^ ((u / 47 + v / 31) * 198443u);
        source[f][y * W + x] = Pixel{uint8_t(s >> 8), uint8_t(v % 256),
                                     uint8_t((u ^ v) & 128 ? 255 : 0), 255};
      }
  }
  auto &p = rolling.p;
  auto run = [&](int m, int f, bool draw) {
    if (m == 2)
      rolling.update(source[f].data(), step * (phase[f] - phase[(f + 3) % 4]),
                     upright);
    else
      p.reduce(source[f].data(), m ? reverse4 : dense);
    p.filter();
    if (draw)
      p.draw<fit16>(out.data());
    sink += unsigned(p.filtered[p.nx * 9 + 6][0]) + (draw ? out[500][0] : 0);
  };
  p.reduce(source[3].data(), dense);
  for (int f = 0; f < 4; f++) {
    reference.run(source[f], ref, {"dense", dense, fit16});
    run(2, f, true);
    if (memcmp(reference.tiles.data(), p.tiles.data(),
               p.tiles.size() * sizeof(Color)) ||
        memcmp(ref.data(), out.data(), out.size() * sizeof(Pixel))) {
      std::fprintf(stderr, "CPU transport mismatch\n");
      std::abort();
    }
  }
  std::mt19937 rng(123 + step);
  int order[] = {0, 1, 2, 3, 4, 5};
  for (int i = -2; i < 11; i++) {
    std::shuffle(order, order + 6, rng);
    for (int j : order) {
      int m = j % 3;
      if (m == 2)
        p.reduce(source[3].data(), dense);
      const auto start = Clock::now();
      for (int f = 0; f < 4; f++)
        run(m, f, j >= 3);
      double us =
          std::chrono::duration<double, std::micro>(Clock::now() - start)
              .count() /
          4;
      if (i >= 0)
        std::printf("%s,%d,%s,%s,%d,%.3f\n",
                    upright ? "vertical" : "horizontal", step,
                    m == 0   ? "dense"
                    : m == 1 ? "reverse"
                             : "strip",
                    j >= 3 ? "draw" : "field", i, us);
    }
  }
}
} // namespace
int main() {
  selfTest();
  std::puts("axis,step,method,output,round,us");
  for (int d : {1, 4, 8, 16, 31})
    for (bool u : {false, true})
      study(d, u);
}
