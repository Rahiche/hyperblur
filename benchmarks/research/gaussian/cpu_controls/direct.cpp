// Independent control. No HyperBlur sources, objects, filters or headers.
// A separable tent resampler, Gaussian at step 16, cubic B-spline, bilinear.
#include <algorithm>
#include <arm_neon.h>
#include <cmath>
#include <cstdint>
#include <dispatch/dispatch.h>
#include <memory>
#include <vector>
namespace basic {
using V = float32x4_t;
using U = uint16x8_t;
using W = uint32x4_t;
template <class Body> void split(int n, int size, Body work) {
  if (n == 1) {
    work(0, size);
    return;
  }
  struct Job {
    int n, size;
    Body &work;
  };
  Job task{n, size, work};
  dispatch_apply_f(n, DISPATCH_APPLY_AUTO, &task, [](void *ptr, size_t i) {
    auto &j = *static_cast<Job *>(ptr);
    j.work((i * j.size) / j.n, ((i + 1) * j.size) / j.n);
  });
}
// One 4x4 mean, still in unnormalized integer units.
inline uint16x4_t box(const uint8_t *const *y, int offset) {
  auto pair = [](uint8x16_t v) {
    return vaddl_u8(vget_low_u8(v), vget_high_u8(v));
  };
  U p = pair(vld1q_u8(y[0] + offset)) + pair(vld1q_u8(y[1] + offset));
  U q = pair(vld1q_u8(y[2] + offset)) + pair(vld1q_u8(y[3] + offset));
  return vget_low_u16(p + q) + vget_high_u16(p + q);
}
// Work in disjoint strips between centers. A pixel contributes to four
// neighbors. Complementary weights sum to 2N. With either phase count,
// the maximum one-sided vertical subtotal is 255*256, fitting uint16.
template <int P>
void splat(const uint8_t *x, int w, int h, V *result, int nx, int ny,
           int tasks) {
  constexpr int N = 16 / P, K = N == 4 ? 3 : 5, pad = 48 / P;
  constexpr float norm = 1.f / (4.f * N * N * N * N * P * P);
  split(tasks, ny + 4, [&](int first, int last) {
    std::unique_ptr<U[]> scratch(new U[w / P + 2 * pad]);
    auto a = scratch.get() + pad;
    std::vector<W> old(nx + 4);
    for (int band = first - 3; band < last - 2; band++) {
      const uint8_t *rows[16];
      for (int j = 0; j < 16; j++)
        rows[j] = x + 4 * w * std::clamp(16 * band + 8 + j, 0, h - 1);
      if constexpr (P == 4) {
        for (int i = 0; i < w; i += 4) {
          auto A = box(rows, 4 * i), B = box(rows + 4, 4 * i),
               C = box(rows + 8, 4 * i), D = box(rows + 12, 4 * i);
          auto sum = A + B + C + D;
          auto down = vmla_n_u16(vmla_n_u16(vmla_n_u16(A, B, 3), C, 5), D, 7);
          a[i / 4] = vcombine_u16(vshl_n_u16(sum, K) - down, down);
        }
      } else {
        for (int i = 0; i < w; i += 4) {
          U s0 = {}, s1 = {}, d0 = {}, d1 = {};
          for (int j = 0; j < 16; j++) {
            auto raw = vld1q_u8(rows[j] + 4 * i);
            auto weight = vdup_n_u8(1 + 2 * j);
            s0 = vaddw_u8(s0, vget_low_u8(raw));
            s1 = vaddw_high_u8(s1, raw);
            d0 = vmlal_u8(d0, vget_low_u8(raw), weight);
            d1 = vmlal_u8(d1, vget_high_u8(raw), weight);
          }
          U u0 = vshlq_n_u16(s0, K) - d0, u1 = vshlq_n_u16(s1, K) - d1;
          a[i] = vcombine_u16(vget_low_u16(u0), vget_low_u16(d0));
          a[i + 1] = vcombine_u16(vget_high_u16(u0), vget_high_u16(d0));
          a[i + 2] = vcombine_u16(vget_low_u16(u1), vget_low_u16(d1));
          a[i + 3] = vcombine_u16(vget_high_u16(u1), vget_high_u16(d1));
        }
      }
      auto edge = [&](int col) {
        uint16x4_t s = {}, d = {};
        for (int j = 0; j < 16; j++) {
          auto z = vmovl_u8(vld1_u8(rows[j] + (col ? 4 * w - 8 : 0)));
          auto px = col ? vget_high_u16(z) : vget_low_u16(z);
          s += px;
          d = vmla_n_u16(d, px, 1 + 2 * (j / P));
        }
        return vcombine_u16(vmul_n_u16(vshl_n_u16(s, K) - d, P),
                            vmul_n_u16(d, P));
      };
      std::fill_n(a - pad, pad, edge(0));
      std::fill_n(a + w / P, pad, edge(1));
      W prevTop = {}, prevBottom = {};
      for (int q = -3; q < nx + 2; q++) {
        auto p = a + q * N + N / 2;
        W lo = {}, hi = {}, l = {}, r = {};
        for (int j = 0; j < N; j++) {
          U v = p[j];
          lo = vaddw_u16(lo, vget_low_u16(v));
          hi = vaddw_high_u16(hi, v);
          l = vmlal_n_u16(l, vget_low_u16(v), 2 * j + 1);
          r = vmlal_n_u16(r, vget_high_u16(v), 2 * j + 1);
        }
        if (q >= -2) {
          int pos = q + 2;
          W top = prevTop + vshlq_n_u32(lo, K) - l;
          if (band >= first - 2)
            result[(band + 2) * (nx + 4) + pos] =
                vcvtq_f32_u32(old[pos] + top) * norm;
          old[pos] = prevBottom + vshlq_n_u32(hi, K) - r;
        }
        prevTop = l;
        prevBottom = r;
      }
    }
  });
}
// Separable FIR. Two transposes. Build boundary offsets once per call.
void blur(const V *input, V *output, int w, int h,
          const std::vector<float> &taps, int tasks) {
  const int r = int(taps.size() / 2);
  std::vector<int> offsets(h + 2 * r + 2);
  for (int j = 0; j < int(offsets.size()); j++)
    offsets[j] = std::clamp(j - r - 1, 0, h - 1) * w;
  split(tasks, (w + 3) / 4, [&](int first, int last) {
    for (int i = 0; i < h + 2; i++) {
      int j = first * 4;
      for (; j + 4 <= std::min(w, last * 4); j += 4) {
        V v[4] = {};
        for (int k = 0; k < int(taps.size()); k++) {
          auto row = input + offsets[i + k] + j;
          for (int b = 0; b < 4; b++)
            v[b] = vfmaq_n_f32(v[b], row[b], taps[k]);
        }
        for (int b = 0; b < 4; b++)
          output[(j + b) * (h + 2) + i] = v[b];
      }
      for (; j < std::min(w, last * 4); j++) {
        V v = {};
        for (int k = 0; k < int(taps.size()); k++)
          v = vfmaq_n_f32(v, input[offsets[i + k] + j], taps[k]);
        output[j * (h + 2) + i] = v;
      }
    }
  });
}
inline V cubic(V a, V b, V c, V d) {
  V x = a * 27.f;
  x = vfmaq_n_f32(x, b, 235.f);
  x = vfmaq_n_f32(x, c, 121.f);
  return (x + d) * (1.f / 384);
}
void output(const V *grid, int w, int h, uint8_t *y, int tasks) {
  int nx = w / 16;
  split(tasks, h, [&](int begin, int end) {
    std::unique_ptr<V[]> buf(new V[nx + 6]);
    std::unique_ptr<int16x8_t[]> row(new int16x8_t[w]);
    auto first = row.get(), second = first + w / 2;
    auto expand = [&](int j, int16x8_t *dst) {
      int pitch = nx + 6, dir = j % 2 ? -pitch : pitch;
      auto p = grid + pitch * (j / 2 + (j % 2 ? 4 : 1));
      V *a = buf.get();
      for (int i = 0; i < pitch; i++)
        a[i] = cubic(p[i], p[i + dir], p[i + 2 * dir], p[i + 3 * dir]);
      V prev = {};
      for (int i = 0; i <= 2 * nx + 1; i++) {
        int x = i / 2 + (i % 2 ? 4 : 1), d = i % 2 ? -1 : 1;
        V cur = cubic(a[x], a[x + d], a[x + 2 * d], a[x + 3 * d]);
        if (i > 0) {
          V slope = (cur - prev) * 16.f;
          for (int t = i == 1 ? 4 : 0; t < (i == 2 * nx + 1 ? 4 : 8); t += 2) {
            auto l = vcvtnq_s32_f32(vfmaq_n_f32(prev * 128.f, slope, t + .5f));
            auto r = vcvtnq_s32_f32(vfmaq_n_f32(prev * 128.f, slope, t + 1.5f));
            *dst++ = vmovn_high_s32(vmovn_s32(l), r);
          }
        }
        prev = cur;
      }
    };
    int j = (begin + 4) / 8;
    expand(j, first);
    expand(j + 1, second);
    for (int r = begin; r < end; r++) {
      if ((r + 4) / 8 != j) {
        std::swap(first, second);
        expand(++j + 1, second);
      }
      auto f = vdupq_n_s16(((r + 4) % 8 * 2 + 1) * 2048);
      for (int i = 0; i < w / 2; i += 2) {
        auto get = [&](int j) {
          return vreinterpretq_u16_s16(
              vqrdmlahq_s16(first[j], second[j] - first[j], f));
        };
        vst1q_u8(y + 4 * w * r + 8 * i,
                 vrshrn_high_n_u16(vrshrn_n_u16(get(i), 7), get(i + 1), 7));
      }
    }
  });
}
} // namespace basic
extern "C" int direct(const uint8_t *x, uint8_t *y, int w, int h, double s,
                      int mode, int n) {
  using namespace basic;
  if (!x || !y || x == y || w % 16 || w < 32 || w > 8192 || h < 32 ||
      h > 8192 || !std::isfinite(s) || s < 24 || s > 96 || n < 1 || n > 8 ||
      (mode != 200 && mode != 201))
    return 1;
  int nx = w / 16, ny = (h + 15) / 16;
  double v =
      s * s - (mode == 200 ? 16. / 12 + 44. : 513. / 12) - 256. / 3 - 128. / 12;
  int r = std::ceil(4.25 * std::sqrt(v) / 16);
  std::vector<float> g(2 * r + 1);
  double z = 0;
  for (int i = -r; i <= r; i++)
    z += g[i + r] = std::exp(-128. * i * i / v);
  for (auto &f : g)
    f /= z;
  std::vector<V> a((nx + 4) * (ny + 4)), b((nx + 4) * (ny + 6)),
      c((nx + 6) * (ny + 6));
  if (mode == 200)
    splat<4>(x, w, h, a.data(), nx, ny, n);
  else
    splat<1>(x, w, h, a.data(), nx, ny, n);
  blur(a.data(), b.data(), nx + 4, ny + 4, g, n);
  blur(b.data(), c.data(), ny + 6, nx + 4, g, n);
  output(c.data(), w, h, y, n);
  return 0;
}
