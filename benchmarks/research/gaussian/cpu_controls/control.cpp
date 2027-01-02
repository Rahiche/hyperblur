// Isolated study. Reuse the existing Apple production SIMD, scheduling and
// benchmark prototype verbatim. The alternative subfilters are defined here.
#include "../motion4k/cascade.cpp"

namespace comparison {
// Symmetric weights listed from the outside to the center. Normalization
// is a power of two. A = box(4)^2 * box(2), B = box(4)^3, C = box(4)^5.
template <int P> struct Kernel;
template <> struct Kernel<2> {
  static constexpr int half = 4, scale = 32, w[] = {1, 3, 5, 7};
  static constexpr double variance = 44;
};
template <> struct Kernel<3> {
  static constexpr int half = 5, scale = 64, w[] = {1, 3, 6, 10, 12};
  static constexpr double variance = 60;
};
template <> struct Kernel<5> {
  static constexpr int half = 8, scale = 1024,
                       w[] = {1, 5, 15, 35, 65, 101, 135, 155};
  static constexpr double variance = 100;
};
template <int P, class Load> inline F dot(Load load) {
  using A = Kernel<P>;
  F r = {};
  for (int k = 0; k < A::half; k++)
    r = vfmaq_n_f32(r, load(k) + load(2 * A::half - 1 - k), float(A::w[k]));
  return r * (1.f / A::scale);
}
template <int P, bool Smooth>
void reduce(const uint8_t *x, int w, int h, float *dest, int stride, int n) {
  constexpr int half = Kernel<P>::half, N = half * 2, H = half + 8;
  int nx = w / 16, ny = (h + 15) / 16;
  bands(n, ny + 4, [&](int first, int end) {
    std::unique_ptr<F[]> scratch(new F[N * stride + w / 4 + 2 * H]);
    F *a = scratch.get() + N * stride + H;
    F *rows[2 * N];
    for (int k = 0; k < N; k++)
      rows[k] = rows[k + N] = scratch.get() + k * stride;
    int j = 4 * (first - 2) + 2 - half, cursor = 0;
    for (int i = first; i < end; i++) {
      for (; j < 4 * (i - 2) + 2 + half; j++) {
        if constexpr (Smooth)
          tent4(x, w, h, std::clamp(j, -1, ny * 4), a);
        else
          cells<4>(x, w, h, j, a);
        for (int l = 1; l < H; l++) {
          a[-1 - l] = a[-1];
          a[w / 4 + l] = a[w / 4];
        }
        F *out = rows[cursor];
        for (int k = 0; k < nx + 4; k++) {
          const F *p = a + 4 * (k - 2) + 2 - half;
          out[k] = dot<P>([&](int l) { return p[l]; });
        }
        if (++cursor == N)
          cursor = 0;
      }
      F **p = rows + cursor;
      for (int k = 0; k < nx + 4; k++)
        vst1q_f32(dest + 4 * (i * stride + k),
                  dot<P>([&](int l) { return p[l][k]; }));
    }
  });
}
// Evaluate the two quarter phases on a coarse pixel-centered lattice.
// I=1 linear, 2 cubic B-spline, 3 cubic Lagrange, 5 fifth-degree Lagrange.
template <int I> struct Synthesis;
template <> struct Synthesis<1> {
  static constexpr int taps = 2;
  static constexpr float a[] = {.75f, .25f};
  static constexpr double variance = 48;
};
template <> struct Synthesis<2> {
  static constexpr int taps = 4;
  static constexpr float a[] = {27.f / 384, 235.f / 384, 121.f / 384,
                                1.f / 384};
  static constexpr double variance = 256. / 3;
};
template <> struct Synthesis<3> {
  static constexpr int taps = 4;
  static constexpr float a[] = {-7.f / 128, 105.f / 128, 35.f / 128,
                                -5.f / 128};
  static constexpr double variance = 0;
};
// Phase pair of the six-tap binomial expand in libass 0.17.4, expressed
// in floating point. The final zero is padding for the common loop.
template <> struct Synthesis<4> {
  static constexpr int taps = 4;
  static constexpr float a[] = {1.f / 16, 10.f / 16, 5.f / 16, 0.f};
  static constexpr double variance = 80;
};
template <> struct Synthesis<5> {
  static constexpr int taps = 6;
  static constexpr float a[] = {77.f / 8192,   -693.f / 8192, 6930.f / 8192,
                                2310.f / 8192, -495.f / 8192, 63.f / 8192};
  static constexpr double variance = 0;
};
template <int I>
void write(const float *c, int cw, int w, int h, int n, uint8_t *y) {
  auto &ops = hb::select_kernels();
  using S = Synthesis<I>;
  constexpr int len = S::taps, base = 4 - len / 2;
  bands(n, h, [&](int start, int end) {
    std::unique_ptr<F[]> v(new F[cw + w / 8 + 2]);
    F *line = v.get(), *knots = line + cw;
    std::unique_ptr<int16_t[]> q(new int16_t[8 * w]);
    auto top = q.get(), bottom = top + 4 * w;
    auto make = [&](int row, int16_t *out) {
      int step = row & 1 ? -cw : cw;
      auto src = c + 4 * cw * (row / 2 + base + ((row & 1) ? len - 1 : 0));
      for (int i = 0; i < cw; i++) {
        F value = {};
        for (int k = 0; k < len; k++)
          value =
              vfmaq_n_f32(value, vld1q_f32(src + 4 * (i + k * step)), S::a[k]);
        line[i] = value;
      }
      for (int i = 0; i <= w / 16; i++) {
        F left = {}, right = {};
        for (int k = 0; k < len; k++) {
          left = vfmaq_n_f32(left, line[i + base + k], S::a[k]);
          right = vfmaq_n_f32(right, line[i + base + len - 1 - k], S::a[k]);
        }
        knots[2 * i] = left;
        knots[2 * i + 1] = right;
      }
      ops.expand(reinterpret_cast<const float *>(knots), out, 8, w);
    };
    int r = (start + 4) / 8;
    make(r, top);
    make(r + 1, bottom);
    for (int j = start; j < end; j++) {
      int k = j + 4;
      if (j != start && k % 8 == 0) {
        std::swap(top, bottom);
        make(k / 8 + 1, bottom);
      }
      ops.blend(top, bottom, y + 4 * j * w, 4 * w, (2 * (k % 8) + 1) * 2048);
    }
  });
}

template <int P, int I>
int run(const uint8_t *x, uint8_t *y, int w, int h, double s, bool smooth,
        int n) {
  int height = (h + 15) / 16 * 16;
  int aw = pitch(w / 16 + 4), bh = pitch(height / 16 + 8),
      cw = pitch(w / 16 + 8);
  double var = s * s - ((smooth ? 33 : 16) + 128) / 12. - Kernel<P>::variance -
               Synthesis<I>::variance;
  auto kx = same_axis(w, var), ky = same_axis(height, var);
  auto a = std::make_unique<float[]>(4 * (height / 16 + 4) * aw);
  auto b = std::make_unique<float[]>(4 * aw * bh);
  auto c = std::make_unique<float[]>(4 * bh * cw);
  if (smooth)
    reduce<P, true>(x, w, h, a.get(), aw, n);
  else
    reduce<P, false>(x, w, h, a.get(), aw, n);
  fir(n, a.get(), aw, b.get(), bh, ky);
  fir(n, b.get(), bh, c.get(), cw, kx);
  write<I>(c.get(), cw, w, h, n, y);
  return 0;
}
} // namespace comparison
extern "C" int test_filter(const uint8_t *x, uint8_t *y, int w, int h, double s,
                           int mode, int n) {
  if (!x || !y || x == y || w % 16 || w < 32 || w > 8192 || h < 32 ||
      h > 8192 || !std::isfinite(s) || s < 24 || s > 96 || n < 1 || n > 8)
    return 1;
  bool smooth = mode >= 100;
  mode %= 100;
  if (mode == 0)
    return cascade(x, y, w, h, s, 4, 16, -8, (n - 1) * 10 + 5 + smooth);
  switch (mode) {
#define CASE(P, I)                                                             \
  case P * 10 + I:                                                             \
    return comparison::run<P, I>(x, y, w, h, s, smooth, n)
    CASE(2, 1);
    CASE(2, 2);
    CASE(2, 3);
    CASE(2, 5);
    CASE(3, 1);
    CASE(3, 2);
    CASE(3, 3);
    CASE(3, 5);
    CASE(3, 4);
    CASE(5, 4);
    CASE(5, 2);
    CASE(5, 3);
#undef CASE
  default:
    return 2;
  }
}
