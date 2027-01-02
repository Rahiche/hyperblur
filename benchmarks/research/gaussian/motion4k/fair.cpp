// Opt-in parallel control. Use the native Area plan functions and SIMD
// kernels, splitting independent work by the same schedule as Cascade.
#include "area.cpp"
#include "bands.h"
extern "C" int fair(const uint8_t *x, uint8_t *y, int w, int h, double s, int t,
                    int u, int n) {
  if ((t != 4 && t != 8 && t != 16) || (u != 8 && u != 16) || w % 16 || n < 1 ||
      n > 8)
    return 1;
  auto &ops = hb::select_kernels();
  int nx = hb::cells(w, t), ny = hb::cells(h, t);
  int aw = hb::pitch(nx), bh = hb::pitch(hb::cells(h, u)),
      cw = hb::pitch(hb::cells(w, u));
  auto kx = hb::make_axis(w, t, u, s), ky = hb::make_axis(h, t, u, s);
  std::vector<float> a(4 * (ny + 2) * aw), b(4 * aw * bh), c(4 * bh * cw);
  bands(n, ny + 2, [&](int first, int last) {
    std::vector<uint16_t> sums(w * 4);
    for (int i = first; i < last; i++) {
      int count = (i == 0 || i == ny + 1) ? 1 : t;
      const uint8_t *rows[16];
      for (int k = 0; k < count; k++)
        rows[k] = x + 4 * w * std::clamp((i - 1) * t + k, 0, h - 1);
      ops.sum(rows, count, sums.data(), 4 * w);
      auto row = a.data() + 4 * i * aw;
      for (int k = 0; k < 4; k++) {
        row[k] = float(sums[k]) / count;
        row[(nx + 1) * 4 + k] = float(sums[4 * w - 4 + k]) / count;
      }
      ops.reduce(sums.data(), row + 4, nx, t, 1.f / (t * count));
    }
  });
  fir(n, a.data(), aw, b.data(), bh, ky);
  fir(n, b.data(), bh, c.data(), cw, kx);
  writebands(n, c.data(), cw, u, w, h, y);
  return 0;
}
