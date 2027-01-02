// Research-only Apple Silicon. Opaque RGBA8, aligned dimensions.
#include "area.h"
#include "bands.h"
#include <algorithm>
#include <arm_neon.h>
#include <cmath>
#include <memory>
#include <vector>
using F = float32x4_t;
using namespace hb;
namespace {
#include "tent.h"
constexpr int G = 2;
int pitch(int n) { return (n + 7) & ~7; }
Axis axis(int n, int grid, int step, double variance, int guards) {
  int count = n / step;
  Axis out(count + 2 * guards);
  for (int i = 0; i < count + 2 * guards; i++) {
    double center = (i - guards + .5) * step;
    int r = int(std::ceil(4.25 * std::sqrt(variance) / grid));
    int a = int(std::floor(center / grid)) - r, b = a + 2 * r;
    int last = n / grid + 2 * G - 1;
    auto fold = [&](int j) { return std::clamp(j + G, 0, last); };
    auto &row = out[i];
    row.first = fold(a);
    row.weights.resize(fold(b) - row.first + 1);
    double sum = 0;
    for (int j = a; j <= b; j++) {
      double d = (j + .5) * grid - center;
      double v = std::exp(-.5 * d * d / variance);
      row.weights[fold(j) - row.first] += v;
      sum += v;
    }
    for (auto &f : row.weights)
      f /= sum;
  }
  return out;
}
template <int T> void cells(const uint8_t *x, int w, int h, int j, F *row) {
  const uint8_t *v[T];
  for (int k = 0; k < T; k++)
    v[k] = x + 4 * w * std::clamp(T * j + k, 0, h - 1);
  for (int i = 0; i < w; i += 4) {
    auto z = vmovl_u8(vget_low_u8(vld1q_u8(v[0] + 4 * i)));
    auto u = vmovl_high_u8(vld1q_u8(v[0] + 4 * i));
    for (int k = 1; k < T; k++) {
      auto y = vld1q_u8(v[k] + 4 * i);
      z = vaddw_u8(z, vget_low_u8(y));
      u = vaddw_high_u8(u, y);
    }
    if (i == 0)
      row[-1] = vcvtq_f32_u32(vmovl_u16(vget_low_u16(z))) * (1.f / T);
    if (i == w - 4)
      row[w / T] = vcvtq_f32_u32(vmovl_high_u16(u)) * (1.f / T);
    if constexpr (T == 4) {
      auto p = z + u;
      row[i / 4] = vcvtq_f32_u32(vaddl_u16(vget_low_u16(p), vget_high_u16(p))) *
                   (1.f / 16);
    } else {
      row[i / 2] =
          vcvtq_f32_u32(vaddl_u16(vget_low_u16(z), vget_high_u16(z))) * .25f;
      row[i / 2 + 1] =
          vcvtq_f32_u32(vaddl_u16(vget_low_u16(u), vget_high_u16(u))) * .25f;
    }
  }
}
template <int D> inline F fold(const F *p, int stride) {
  if constexpr (D == 1) {
    return p[0];
  } else if constexpr (D == 8) {
    constexpr int coeff[11] = {1, 3, 6, 10, 15, 21, 28, 36, 42, 46, 48};
    F sum = {};
    for (int j = 0; j < 11; j++)
      sum = vfmaq_n_f32(sum, p[j * stride] + p[(21 - j) * stride],
                        float(coeff[j]));
    return sum * (1.f / 512);
  } else if constexpr (D == 2) {
    F outer = p[0] + p[3 * stride], inner = p[stride] + p[2 * stride];
    return vfmaq_n_f32(outer, inner, 3.f) * .125f;
  } else {
    F a = p[0] + p[9 * stride], b = p[stride] + p[8 * stride],
      c = p[2 * stride] + p[7 * stride], d = p[3 * stride] + p[6 * stride],
      e = p[4 * stride] + p[5 * stride];
    a = vfmaq_n_f32(a, b, 3.f);
    a = vfmaq_n_f32(a, c, 6.f);
    a = vfmaq_n_f32(a, d, 10.f);
    return vfmaq_n_f32(a, e, 12.f) * (1.f / 64);
  }
}
template <int T, int D, bool tent = false>
void project(const uint8_t *x, int w, int h, int height, float *dest, int pitch,
             int n) {
  constexpr int H = G * D + D;
  const int nx = w / (T * D), ny = height / (T * D);

  auto work = std::make_unique<F[]>((height / T + 2 * H + 1) * pitch);
  F *temp = work.get() + H * pitch;
  bands(n, height / T + 2, [&](int start, int end) {
    auto columns = std::make_unique<F[]>(w / T + 2 * H + 1);
    F *row = columns.get() + H;
    for (int j = start - 1; j < end - 1; j++) {
      if constexpr (tent && T == 4)
        tent4(x, w, h, j, row);
      else if constexpr (tent)
        tent2(x, w, h, j, row);
      else
        cells<T>(x, w, h, j, row);
      for (int k = 1; k < H; k++) {
        row[-1 - k] = row[-1];
        row[w / T + k] = row[w / T];
      }
      for (int i = -G; i < nx + G; i++)
        temp[j * pitch + i + G] = fold<D>(row + i * D - (D - 1), 1);
    }
  });
  for (int j = 2; j <= H; j++) {
    std::copy_n(temp - pitch, pitch, temp - j * pitch);
    std::copy_n(temp + height / T * pitch, pitch,
                temp + (height / T + j - 1) * pitch);
  }
  bands(n, ny + 2 * G, [&](int start, int end) {
    for (int i = start - G; i < end - G; i++) {
      auto in = temp + (i * D - (D - 1)) * pitch;
      for (int j = 0; j < pitch; j++)
        vst1q_f32(dest + 4 * ((i + G) * pitch + j), fold<D>(in + j, pitch));
    }
  });
}
#include "ring.h"
} // namespace
#include "fused.h"
#include "refine.h"
#include "rows.h"
extern "C" int cascade(const uint8_t *x, uint8_t *y, int w, int h, double s,
                       int t, int g, int u, int fast) {
  const int n = 1 + fast / 10;
  fast %= 10;
  const bool ring = fast == 5 || fast == 6;
  if (ring)
    fast -= 2;
  const bool stream = fast == 3 || fast == 4;
  if (stream) {
    if (t != 4 || g != 16 || u != -8)
      return 1;
    fast = fast == 3 ? 0 : 2;
  }
  if (n < 1 || n > 8 || fast < 0 || fast > 2 || !x || !y || x == y || w < 32 ||
      h < 32 || w > 16384 || h > 16384 || w % 8 || !std::isfinite(s) ||
      s < 20 || s > 128 || (t != 2 && t != 4) ||
      (g != 2 * t && g != 4 * t && !(t == 2 && g == 16) &&
       !(t == 4 && g == 4)) ||
      (u != 4 && u != 8 && u != 16 && u != -4 && u != -8))
    return 1;
  const bool refine = u < 0;
  u = std::abs(u);
  const int spacing = refine ? u * 2 : u, guard = refine ? 4 : 1;
  if (w % spacing || w % g)
    return 1;
  const int align = std::max(g, spacing),
            height = (h + align - 1) / align * align;
  auto &ops = select_kernels();
  int aw = pitch(w / g + 2 * G), bh = pitch(height / spacing + 2 * guard),
      cw = pitch(w / spacing + 2 * guard);
  if (fast == 2 && g != 16)
    return 1;
  const double variance = s * s - ((fast == 2 ? 2 * t * t + 1 : t * t) +
                                   3. * (g * g - t * t) + 2 * u * u) /
                                      12.;
  auto kx = stream ? same_axis(w, variance)
                   : axis(w, g, spacing, variance, guard),
       ky = stream ? same_axis(height, variance)
                   : axis(height, g, spacing, variance, guard);
  auto a = std::make_unique<float[]>(4 * (height / g + 2 * G) * aw);
  auto b = std::make_unique<float[]>(4 * aw * bh);
  auto c = std::make_unique<float[]>(4 * bh * cw);
  if (ring) {
    if (fast == 2)
      ring_project<true>(x, w, h, a.get(), aw, n);
    else
      ring_project<false>(x, w, h, a.get(), aw, n);
  } else if (fast == 2) {
    if (t == 4)
      project<4, 4, true>(x, w, h, height, a.get(), aw, n);
    else
      project<2, 8, true>(x, w, h, height, a.get(), aw, n);
  } else if (t == 4) {
    if (g == 4)
      project<4, 1>(x, w, h, height, a.get(), aw, n);
    else if (g == 16)
      project<4, 4>(x, w, h, height, a.get(), aw, n);
    else
      project<4, 2>(x, w, h, height, a.get(), aw, n);
  } else {
    if (g == 16)
      project<2, 8>(x, w, h, height, a.get(), aw, n);
    else if (g == 8)
      project<2, 4>(x, w, h, height, a.get(), aw, n);
    else
      project<2, 2>(x, w, h, height, a.get(), aw, n);
  }
  fir(n, a.get(), aw, b.get(), bh, ky);
  fir(n, b.get(), bh, c.get(), cw, kx);
  if (stream) {
    stream_rows(c.get(), cw, w, h, n, y);
    return 0;
  }
  if (refine) {
    int fy = pitch(height / u + 2), fx = pitch(w / u + 2);
    auto tmp = std::make_unique<float[]>(4 * cw * fy);
    auto grid = std::make_unique<float[]>(4 * fy * fx);
    subdivide(c.get(), cw, cw, height / spacing, tmp.get(), fy);
    subdivide(tmp.get(), fy, fy, w / spacing, grid.get(), fx);
    c.swap(grid);
    cw = fx;
  }
  if (n > 1) {
    writebands(n, c.get(), cw, u, w, h, y);
    return 0;
  }
  auto mem = std::make_unique<int16_t[]>(w * 8);
  auto top = mem.get(), bottom = top + 4 * w;
  auto expand = [&](int i, int16_t *p) {
    ops.expand(c.get() + 4 * i * cw, p, u, w);
  };
  expand(0, top);
  expand(1, bottom);
  for (int j = 0; j < h; j++) {
    int k = j + u / 2;
    if (k % u == 0) {
      std::swap(top, bottom);
      expand(k / u + 1, bottom);
    }
    if (fast == 1 && u == 8 && k % 8 == 0 && j + 8 <= h) {
      stripe(top, bottom, y + 4 * j * w, 4 * w);
      j += 7;
      continue;
    }
    ops.blend(top, bottom, y + 4 * j * w, 4 * w,
              (2 * (k % u) + 1) * (16384 / u));
  }
  return 0;
}
