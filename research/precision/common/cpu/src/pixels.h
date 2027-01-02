// SPDX-License-Identifier: MIT
// Dense tile means and half-cell ramps. All pixel I/O permits unaligned rows.
#pragma once
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>

#if !defined(HB_PORTABLE) && defined(__aarch64__)
#define HB_NEON 1
#include <arm_neon.h>
#elif !defined(HB_PORTABLE) && (defined(__SSE2__) || defined(_M_X64))
#define HB_SSE2 1
#include <emmintrin.h>
#endif

namespace pixels {
struct alignas(16) Color {
    float v[4];
};

inline Color operator+(Color a, Color b) {
    for (int i = 0; i < 4; ++i)
        a.v[i] += b.v[i];
    return a;
}
inline Color operator*(Color a, float k) {
    for (auto &v : a.v)
        v *= k;
    return a;
}
inline Color load(const uint8_t *p) {
    return {{float(p[0]), float(p[1]), float(p[2]), float(p[3])}};
}

template <int T> inline Color average(const uint8_t *p, size_t stride) {
    constexpr float scale = 1.f / (T * T);
#if defined(HB_NEON) || defined(HB_SSE2)
    // A 32x32 cell needs two sets of partial sums to stay within uint16_t.
    constexpr int groups = T == 32 ? 2 : 1;
    Color sum{};
    for (int g = 0; g < groups; ++g) {
#if defined(HB_NEON)
        uint16x8_t lo = vdupq_n_u16(0), hi = lo;
#else
        auto z = _mm_setzero_si128(), lo = z, hi = z;
#endif
        for (int y = g * T / groups; y < (g + 1) * T / groups; ++y) {
            for (int x = 0; x < T; x += 4) {
                const uint8_t *row = p + y * stride + 4 * x;
#if defined(HB_NEON)
                auto a = vld1q_u8(row);
                lo = vaddw_u8(lo, vget_low_u8(a));
                hi = vaddw_high_u8(hi, a);
#else
                auto a = _mm_loadu_si128(reinterpret_cast<const __m128i *>(row));
                lo = _mm_add_epi16(lo, _mm_unpacklo_epi8(a, z));
                hi = _mm_add_epi16(hi, _mm_unpackhi_epi8(a, z));
#endif
            }
        }
        Color part;
#if defined(HB_NEON)
        auto u = vaddq_u16(lo, hi);
        vst1q_f32(part.v, vcvtq_f32_u32(vaddl_u16(vget_low_u16(u), vget_high_u16(u))));
#else
        auto u = _mm_add_epi16(lo, hi);
        auto total = _mm_add_epi32(_mm_unpacklo_epi16(u, z), _mm_unpackhi_epi16(u, z));
        _mm_store_ps(part.v, _mm_cvtepi32_ps(total));
#endif
        sum = sum + part;
    }
#else
    Color sum{};
    for (int y = 0; y < T; ++y)
        for (int x = 0; x < T; ++x)
            sum = sum + load(p + y * stride + 4 * x);
#endif
    return sum * scale;
}

#if defined(HB_NEON)
using Knot = uint16x4_t;
inline Knot knot(Color a) { return vmovn_u32(vcvtnq_u32_f32(vmulq_n_f32(vld1q_f32(a.v), 8.f))); }
#elif defined(HB_SSE2)
using Knot = __m128i;
inline Knot knot(Color a) {
    auto k = _mm_cvtps_epi32(_mm_mul_ps(_mm_load_ps(a.v), _mm_set1_ps(8.f)));
    return _mm_packs_epi32(k, k);
}
#else
struct Knot {
    int v[4];
};
inline Knot knot(Color a) {
    Knot k;
    for (int i = 0; i < 4; i++)
        k.v[i] = int(std::nearbyint(a.v[i] * 8.f));
    return k;
}
#endif

// Interpolate Q3 knots at pixel centers. SIMD numerators wrap modulo 65536,
// but each final value including the rounding bias lies in [128,65408].
template <int N> inline void ramp(uint8_t *dst, Knot a, Knot b) {
#if defined(HB_NEON)
    auto delta = vmul_n_u16(vsub_u16(b, a), 16 / N);
    auto first = vadd_u16(vadd_u16(vshl_n_u16(a, 5), delta), vdup_n_u16(128));
    auto p = vcombine_u16(first, vadd_u16(first, vshl_n_u16(delta, 1)));
    auto step = vshlq_n_u16(vcombine_u16(delta, delta), 2);
    if constexpr (N == 2)
        vst1_u8(dst, vshrn_n_u16(p, 8));
    for (int i = 0; i < N / 4; i++) {
        auto q = vaddq_u16(p, step);
        vst1q_u8(dst + 16 * i, vshrn_high_n_u16(vshrn_n_u16(p, 8), q, 8));
        p = vaddq_u16(q, step);
    }
#elif defined(HB_SSE2)
    constexpr int shift = N == 16 ? 0 : N == 8 ? 1 : N == 4 ? 2 : 3;
    auto delta = _mm_slli_epi16(_mm_sub_epi16(b, a), shift);
    auto first = _mm_add_epi16(_mm_add_epi16(_mm_slli_epi16(a, 5), delta), _mm_set1_epi16(128));
    auto p = _mm_unpacklo_epi64(first, _mm_add_epi16(first, _mm_slli_epi16(delta, 1)));
    auto step = _mm_slli_epi16(delta, 2);
    if constexpr (N == 2) {
        auto q = _mm_srli_epi16(p, 8);
        _mm_storel_epi64(reinterpret_cast<__m128i *>(dst), _mm_packus_epi16(q, q));
    }
    for (int i = 0; i < N / 4; i++) {
        auto q = _mm_add_epi16(p, step);
        auto out = _mm_packus_epi16(_mm_srli_epi16(p, 8), _mm_srli_epi16(q, 8));
        _mm_storeu_si128(reinterpret_cast<__m128i *>(dst + 16 * i), out);
        p = _mm_add_epi16(q, step);
    }
#else
    for (int i = 0; i < N; i++)
        for (int c = 0; c < 4; c++)
            dst[4 * i + c] =
                uint8_t(((2 * N - 1 - 2 * i) * a.v[c] + (1 + 2 * i) * b.v[c] + 8 * N) / (16 * N));
#endif
}
} // namespace pixels
