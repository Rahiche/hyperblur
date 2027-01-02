// Independent, deliberately aggressive x86 comparison. This benchmark only
// handles the specified aligned dimensions, opaque packed BGRA8 and AVX2.
// No HyperBlur internals. Exact area blocks -> separable sampled Gaussian
// at output knots -> linear x then y, with Q7 intermediate rows.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <immintrin.h>
#include <vector>

struct Tap {
  int first;
  std::vector<float> weights;
};

// Input means are at (i+1/2)*t. Center output intervals of length u on
// input boundaries. The first and last knots lie half a step outside.
// Fold all weights outside the image onto actual edge-pixel averages.
static std::vector<Tap> axis(int n, int t, int u, double s) {
  std::vector<Tap> rows;
  const double v = s * s - (t * t + 2 * u * u) / 12.;
  for (int k = 0; k < n / u + 2; ++k) {
    const double center = (k - .5) * u;
    int i0 = int(std::floor((center - 4 * std::sqrt(v)) / t - .5));
    int i1 = int(std::ceil((center + 4 * std::sqrt(v)) / t - .5));
    Tap row;
    row.first = std::max(0, i0 + 1);
    row.weights.resize(std::min(n / t + 1, i1 + 1) - row.first + 1);
    double sum = 0;
    for (int i = i0; i <= i1; ++i) {
      double x = (i + .5) * t - center;
      double a = std::exp(-.5 * x * x / v);
      row.weights[std::clamp(i + 1, 0, n / t + 1) - row.first] += float(a);
      sum += a;
    }
    for (auto &a : row.weights)
      a /= float(sum);
    rows.push_back(std::move(row));
  }
  return rows;
}

// Each group of 16 colors shares coefficients. Store the result
// transposed, so the next separable pass is also unit stride.
static void filter(const float *src, int pitch, float *dst, int dp, int len,
                   const std::vector<Tap> &kernel) {
  for (int i = 0; i < int(kernel.size()); ++i) {
    const auto &tap = kernel[i];
    for (int j = 0; j < len; j += 16) {
      int offset = 4 * (tap.first * pitch + j);
      __m256 v[8] = {};
      for (float w : tap.weights) {
        __m256 a = _mm256_set1_ps(w);
        for (int l = 0; l < 8; l++)
          v[l] = _mm256_fmadd_ps(a, _mm256_loadu_ps(src + offset + 8 * l), v[l]);
        offset += 4 * pitch;
      }
      for (int l = 0; l < 8; l++) {
        auto *d = dst + 4 * ((j + 2 * l) * dp + i);
        _mm_storeu_ps(d, _mm256_castps256_ps128(v[l]));
        _mm_storeu_ps(d + dp * 4, _mm256_extractf128_ps(v[l], 1));
      }
    }
  }
}

struct Plan {
  int w, h, t, u, aw, ah, bh;
  std::vector<Tap> x, y;
  std::vector<float> a, b, c;
  std::vector<uint16_t> sums;
  std::vector<int16_t> lines;
  static int pad(int n) { return (n + 15) & ~15; }
  Plan(int W, int H, int T, int U, double s)
      : w(W), h(H), t(T), u(U), aw(pad(w / t + 2)), ah(pad(h / t + 2)),
        bh(pad(h / u + 2)), x(axis(w, t, u, s)), y(axis(h, t, u, s)),
        a(4 * aw * ah), b(4 * aw * bh), c(4 * pad(w / u + 2) * bh), sums(w * 4),
        lines(4 * w * (h / u + 2)) {}

  template <int T> void reduce(const uint8_t *src) {
    const int stride = w * 4;
    for (int i = 0; i < h / T + 2; i++) {
      const bool edge = i == 0 || i == h / T + 1;
      const uint8_t *p = src + stride * std::clamp((i - 1) * T, 0, h - 1);
      int rows = edge ? 1 : T;
      for (int j = 0; j < stride; j += 32) {
        __m256i lo = _mm256_setzero_si256(), hi = lo;
        for (int k = 0; k < rows; k++) {
          auto *r = (const __m128i *)(p + k * stride + j);
          lo = _mm256_add_epi16(lo, _mm256_cvtepu8_epi16(_mm_loadu_si128(r)));
          hi = _mm256_add_epi16(hi,
                                _mm256_cvtepu8_epi16(_mm_loadu_si128(r + 1)));
        }
        _mm256_storeu_si256((__m256i *)&sums[j], lo);
        _mm256_storeu_si256((__m256i *)&sums[j + 16], hi);
      }
      float *d = a.data() + 4 * i * aw;
      for (int k = 0; k < 4; k++) {
        d[k] = float(sums[k]) / rows;
        d[(w / T + 1) * 4 + k] = float(sums[stride - 4 + k]) / rows;
      }
      const __m128 scale = _mm_set1_ps(1.f / (T * rows));
      for (int j = 0; j < w; j += T) {
        __m256i v = _mm256_setzero_si256();
        for (int k = 0; k < T; k += 2) {
          __m128i q = _mm_loadu_si128((__m128i *)&sums[(j + k) * 4]);
          v = _mm256_add_epi32(v, _mm256_cvtepu16_epi32(q));
        }
        auto sum = _mm_add_epi32(_mm256_castsi256_si128(v),
                                 _mm256_extracti128_si256(v, 1));
        _mm_storeu_ps(d + 4 * (j / T + 1),
                      _mm_mul_ps(scale, _mm_cvtepi32_ps(sum)));
      }
    }
  }
  void apply(const uint8_t *src, uint8_t *dst) {
    switch (t) {
    case 2:
      reduce<2>(src);
      break;
    case 4:
      reduce<4>(src);
      break;
    case 8:
      reduce<8>(src);
      break;
    case 16:
      reduce<16>(src);
      break;
    case 32:
      reduce<32>(src);
      break;
    }
    filter(a.data(), aw, b.data(), bh, aw, y);
    filter(b.data(), bh, c.data(), pad(w / u + 2), bh, x);
    const int stride = w * 4, cp = 4 * pad(w / u + 2);
    // For these even spacings pairs of pixels always share their two knots.
    for (int i = 0; i < h / u + 2; ++i) {
      float *p = c.data() + cp * i;
      auto *row = lines.data() + stride * i;
      for (int j = 0; j < w / u + 1; ++j) {
        auto l = _mm256_broadcast_ps((const __m128 *)&p[4 * j]);
        auto r = _mm256_broadcast_ps((const __m128 *)&p[4 * j + 4]);
        auto base = _mm256_mul_ps(l, _mm256_set1_ps(128.f));
        auto slope =
            _mm256_mul_ps(_mm256_sub_ps(r, l), _mm256_set1_ps(128.f / u));
        int start = j == 0 ? u / 2 : 0, end = j == w / u ? u / 2 : u;
        for (int k = start; k < end; k += 2) {
          auto f = _mm256_set_m128(_mm_set1_ps(k + 1.5f), _mm_set1_ps(k + .5f));
          auto v = _mm256_cvtps_epi32(_mm256_fmadd_ps(f, slope, base));
          auto q = _mm_packs_epi32(_mm256_castsi256_si128(v),
                                   _mm256_extracti128_si256(v, 1));
          _mm_storeu_si128((__m128i *)(row + 4 * (j * u - u / 2 + k)), q);
        }
      }
    }
    for (int i = 0; i < h; ++i) {
      int k = i + u / 2;
      auto *p = lines.data() + stride * (k / u);
      auto f = _mm256_set1_epi16((2 * (k % u) + 1) * (16384 / u));
      auto bias = _mm256_set1_epi16(64);
      for (int j = 0; j < stride; j += 32) {
        auto interp = [&](int n) {
          auto l = _mm256_loadu_si256((const __m256i *)(p + n));
          auto r = _mm256_loadu_si256((const __m256i *)(p + n + stride));
          auto shift = _mm256_mulhrs_epi16(_mm256_sub_epi16(r, l), f);
          return _mm256_srli_epi16(
              _mm256_add_epi16(_mm256_add_epi16(l, shift), bias), 7);
        };
        auto bytes = _mm256_packus_epi16(interp(j), interp(j + 16));
        _mm256_storeu_si256((__m256i *)(dst + i * stride + j),
                            _mm256_permute4x64_epi64(bytes, 0xd8));
      }
    }
  }
};

extern "C" Plan *area_create(int w, int h, int t, int u, int sigma) {
  if (w != 1344 || h != 864 || t < 2 || t > 32 || (t & (t - 1)) || u < 4 ||
      u > 32 || (u & (u - 1)) || sigma < 16 || sigma > 96 || t > sigma ||
      u > sigma)
    return nullptr;
  return new Plan(w, h, t, u, sigma);
}
extern "C" void area_run(Plan *p, const uint8_t *src, uint8_t *dst) {
  p->apply(src, dst);
}
extern "C" void area_free(Plan *p) { delete p; }
