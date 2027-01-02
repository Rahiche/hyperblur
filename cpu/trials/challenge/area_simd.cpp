// SPDX-License-Identifier: MIT
// This translation unit is entered only after runtime dispatch in area.cpp.
#include "area.h"
#include <algorithm>
#if defined(HB_AREA_X86)
#include <immintrin.h>
#if defined(__clang__) || defined(__GNUC__)
#define HB_VECTOR __attribute__((target("avx2,fma")))
#endif
#elif defined(HB_AREA_NEON)
#if defined(_MSC_VER) && !defined(__clang__)
#include <arm64_neon.h>
#else
#include <arm_neon.h>
#endif
#endif
#ifndef HB_VECTOR
#define HB_VECTOR
#endif

#if defined(HB_AREA_X86) || defined(HB_AREA_NEON)
namespace hb {
namespace {
// There are at most 32 rows per vertical sum. Widen to 32 bits before
// summing horizontally, where a white 32x32 block exceeds 16 bits.
HB_VECTOR void sum(const uint8_t *const *rows, int count, uint16_t *dst, int bytes) {
    for (int j = 0; j < bytes; j += 32) {
#ifdef HB_AREA_X86
        __m256i lo = _mm256_setzero_si256(), hi = lo;
        for (int k = 0; k < count; ++k) {
            auto p = reinterpret_cast<const __m128i *>(rows[k] + j);
            lo = _mm256_add_epi16(lo, _mm256_cvtepu8_epi16(_mm_loadu_si128(p)));
            hi = _mm256_add_epi16(hi, _mm256_cvtepu8_epi16(_mm_loadu_si128(p + 1)));
        }
        _mm256_storeu_si256(reinterpret_cast<__m256i *>(dst + j), lo);
        _mm256_storeu_si256(reinterpret_cast<__m256i *>(dst + j + 16), hi);
#else
        uint16x8_t a = vdupq_n_u16(0), b = a, c = a, d = a;
        for (int k = 0; k < count; ++k) {
            auto l = vld1q_u8(rows[k] + j), r = vld1q_u8(rows[k] + j + 16);
            a = vaddw_u8(a, vget_low_u8(l));
            b = vaddw_high_u8(b, l);
            c = vaddw_u8(c, vget_low_u8(r));
            d = vaddw_high_u8(d, r);
        }
        vst1q_u16(dst + j, a);
        vst1q_u16(dst + j + 8, b);
        vst1q_u16(dst + j + 16, c);
        vst1q_u16(dst + j + 24, d);
#endif
    }
}

template <int T> HB_VECTOR void blocks(const uint16_t *src, float *dst, int count, float scale) {
    for (int j = 0; j < count; ++j, src += 4 * T, dst += 4) {
#ifdef HB_AREA_X86
        auto v = _mm256_setzero_si256();
        for (int k = 0; k < T; k += 2) {
            auto q = _mm_loadu_si128(reinterpret_cast<const __m128i *>(src + 4 * k));
            v = _mm256_add_epi32(v, _mm256_cvtepu16_epi32(q));
        }
        auto total = _mm_add_epi32(_mm256_castsi256_si128(v), _mm256_extracti128_si256(v, 1));
        _mm_storeu_ps(dst, _mm_mul_ps(_mm_set1_ps(scale), _mm_cvtepi32_ps(total)));
#else
        auto a = vdupq_n_u32(0), b = a;
        for (int k = 0; k < T; k += 2) {
            auto q = vld1q_u16(src + 4 * k);
            a = vaddw_u16(a, vget_low_u16(q));
            b = vaddw_high_u16(b, q);
        }
        vst1q_f32(dst, vmulq_n_f32(vcvtq_f32_u32(vaddq_u32(a, b)), scale));
#endif
    }
}
HB_VECTOR void reduce(const uint16_t *src, float *dst, int count, int t, float scale) {
    switch (t) {
    case 4:
        return blocks<4>(src, dst, count, scale);
    case 8:
        return blocks<8>(src, dst, count, scale);
    case 16:
        return blocks<16>(src, dst, count, scale);
    case 32:
        return blocks<32>(src, dst, count, scale);
    }
}

// Process multiple adjacent colors per tap and transpose on store, giving
// the second separable pass the same contiguous vector loads as the first.
HB_VECTOR void filter(const float *src, int pitch, float *dst, int dp, const Axis &axis) {
#ifdef HB_AREA_X86
    constexpr int group = 16;
#else
    constexpr int group = 8;
#endif
    for (size_t i = 0; i < axis.size(); ++i) {
        const auto &tap = axis[i];
        for (int j = 0; j < pitch; j += group) {
            size_t offset = 4 * (size_t(tap.first) * pitch + j);
#ifdef HB_AREA_X86
            __m256 v[8] = {};
            for (float w : tap.weights) {
                auto weight = _mm256_set1_ps(w);
                for (int k = 0; k < 8; ++k)
                    v[k] = _mm256_fmadd_ps(weight, _mm256_loadu_ps(src + offset + 8 * k), v[k]);
                offset += 4 * size_t(pitch);
            }
            for (int k = 0; k < 8; ++k) {
                float *d = dst + 4 * (size_t(j + 2 * k) * dp + i);
                _mm_storeu_ps(d, _mm256_castps256_ps128(v[k]));
                _mm_storeu_ps(d + 4 * dp, _mm256_extractf128_ps(v[k], 1));
            }
#else
            float32x4_t v[8] = {};
            for (float w : tap.weights) {
                for (int k = 0; k < 8; ++k)
                    v[k] = vfmaq_n_f32(v[k], vld1q_f32(src + offset + 4 * k), w);
                offset += 4 * size_t(pitch);
            }
            for (int k = 0; k < 8; ++k)
                vst1q_f32(dst + 4 * (size_t(j + k) * dp + i), v[k]);
#endif
        }
    }
}

HB_VECTOR void expand(const float *p, int16_t *dst, int u, int width) {
    const float scale = 128.f / u;
    for (int j = 0; j < width; p += 4) {
        int first = j == 0 ? u / 2 : 0;
        int count = std::min(width - j, u - first);
#ifdef HB_AREA_X86
        auto l = _mm256_broadcast_ps(reinterpret_cast<const __m128 *>(p));
        auto r = _mm256_broadcast_ps(reinterpret_cast<const __m128 *>(p + 4));
        auto base = _mm256_mul_ps(l, _mm256_set1_ps(128.f));
        auto slope = _mm256_mul_ps(_mm256_sub_ps(r, l), _mm256_set1_ps(scale));
        for (int i = first; i < first + count; i += 2, dst += 8) {
            auto f = _mm256_set_m128(_mm_set1_ps(i + 1.5f), _mm_set1_ps(i + .5f));
            auto v = _mm256_cvtps_epi32(_mm256_fmadd_ps(f, slope, base));
            auto q = _mm_packs_epi32(_mm256_castsi256_si128(v), _mm256_extracti128_si256(v, 1));
            _mm_storeu_si128(reinterpret_cast<__m128i *>(dst), q);
        }
#else
        auto l = vld1q_f32(p), r = vld1q_f32(p + 4);
        auto base = vmulq_n_f32(l, 128.f);
        auto slope = vmulq_n_f32(vsubq_f32(r, l), scale);
        for (int i = first; i < first + count; i += 2, dst += 8) {
            auto a = vcvtnq_s32_f32(vfmaq_n_f32(base, slope, i + .5f));
            auto b = vcvtnq_s32_f32(vfmaq_n_f32(base, slope, i + 1.5f));
            vst1q_s16(dst, vmovn_high_s32(vmovn_s32(a), b));
        }
#endif
        j += count;
    }
}

HB_VECTOR void blend(const int16_t *a, const int16_t *b, uint8_t *dst, int bytes, int f) {
#ifdef HB_AREA_X86
    auto amount = _mm256_set1_epi16(short(f));
    auto bias = _mm256_set1_epi16(64);
    for (int j = 0; j < bytes; j += 32) {
        __m256i out[2];
        for (int k = 0; k < 2; ++k) {
            auto l = _mm256_loadu_si256(reinterpret_cast<const __m256i *>(a + j + 16 * k));
            auto r = _mm256_loadu_si256(reinterpret_cast<const __m256i *>(b + j + 16 * k));
            auto shift = _mm256_mulhrs_epi16(_mm256_sub_epi16(r, l), amount);
            out[k] = _mm256_srli_epi16(_mm256_add_epi16(_mm256_add_epi16(l, shift), bias), 7);
        }
        auto packed = _mm256_packus_epi16(out[0], out[1]);
        _mm256_storeu_si256(reinterpret_cast<__m256i *>(dst + j),
                            _mm256_permute4x64_epi64(packed, 0xd8));
    }
#else
    auto amount = vdupq_n_s16(int16_t(f));
    for (int j = 0; j < bytes; j += 16) {
        uint16x8_t v[2];
        for (int k = 0; k < 2; ++k) {
            auto l = vld1q_s16(a + j + 8 * k), r = vld1q_s16(b + j + 8 * k);
            auto shift = vqrdmulhq_s16(vsubq_s16(r, l), amount);
            v[k] = vreinterpretq_u16_s16(vaddq_s16(l, shift));
        }
        vst1q_u8(dst + j, vrshrn_high_n_u16(vrshrn_n_u16(v[0], 7), v[1], 7));
    }
#endif
}

// Convert one 32-byte group into centered floats once per contributing
// row. Store the eight pixels down columns for the horizontal filter.
HB_VECTOR void project(const uint8_t *src, size_t ss, float *dst, int pitch, int bytes,
                       const Tap &tap) {
    for (int j = 0; j < bytes; j += 32) {
        float *out = dst + size_t(j) * pitch;
#ifdef HB_AREA_X86
        __m256 v[4] = {};
        for (size_t i = 0; i < tap.weights.size(); ++i) {
            const auto weight = _mm256_set1_ps(tap.weights[i]);
            const auto *p = src + i * ss + j;
            for (int k = 0; k < 4; ++k) {
                auto b = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(p + 8 * k));
                auto a = _mm256_cvtepi32_ps(_mm256_cvtepu8_epi32(b));
                v[k] = _mm256_fmadd_ps(_mm256_sub_ps(a, _mm256_set1_ps(128.f)), weight, v[k]);
            }
        }
        for (int k = 0; k < 4; ++k) {
            _mm_storeu_ps(out + size_t(8 * k) * pitch, _mm256_castps256_ps128(v[k]));
            _mm_storeu_ps(out + size_t(8 * k + 4) * pitch, _mm256_extractf128_ps(v[k], 1));
        }
#else
        float32x4_t v[8] = {};
        for (size_t i = 0; i < tap.weights.size(); ++i) {
            const auto *p = src + i * ss + j;
            for (int k = 0; k < 4; ++k) {
                auto a = vmovl_u8(vld1_u8(p + 8 * k));
                auto lo = vcvtq_f32_u32(vmovl_u16(vget_low_u16(a)));
                auto hi = vcvtq_f32_u32(vmovl_high_u16(a));
                v[2*k] = vfmaq_n_f32(v[2*k], vsubq_f32(lo, vdupq_n_f32(128.f)), tap.weights[i]);
                v[2*k+1] = vfmaq_n_f32(v[2*k+1], vsubq_f32(hi, vdupq_n_f32(128.f)), tap.weights[i]);
            }
        }
        for (int k = 0; k < 8; ++k)
            vst1q_f32(out + size_t(4 * k) * pitch, v[k]);
#endif
    }
}

HB_VECTOR void pack(const float *src, int stride, uint8_t *dst, int bytes, const float *weights) {
    for (int j = 0; j < bytes; j += 32) {
#ifdef HB_AREA_X86
        __m256 v[4] = {};
        for (size_t i = 0; i < 8; ++i) {
            auto weight = _mm256_set1_ps(weights[i]);
            for (int k = 0; k < 4; ++k)
                v[k] = _mm256_fmadd_ps(weight, _mm256_loadu_ps(src + i*stride + j + 8*k), v[k]);
        }
        __m256i a[4];
        for (int k = 0; k < 4; ++k)
            a[k] = _mm256_cvttps_epi32(_mm256_add_ps(v[k], _mm256_set1_ps(128.5f)));
        auto b = _mm256_packus_epi16(_mm256_packs_epi32(a[0], a[1]), _mm256_packs_epi32(a[2], a[3]));
        auto order = _mm256_setr_epi32(0,4,1,5,2,6,3,7);
        _mm256_storeu_si256(reinterpret_cast<__m256i *>(dst + j), _mm256_permutevar8x32_epi32(b,order));
#else
        float32x4_t v[8] = {};
        for (size_t i = 0; i < 8; ++i)
            for (int k = 0; k < 8; ++k)
                v[k] = vfmaq_n_f32(v[k], vld1q_f32(src + i*stride + j + 4*k), weights[i]);
        for (int k = 0; k < 8; k += 2) {
            auto lo = vcvtq_u32_f32(vaddq_f32(v[k], vdupq_n_f32(128.5f)));
            auto hi = vcvtq_u32_f32(vaddq_f32(v[k+1], vdupq_n_f32(128.5f)));
            vst1_u8(dst + j + 4*k, vqmovn_u16(vcombine_u16(vqmovn_u32(lo), vqmovn_u32(hi))));
        }
#endif
    }
}
} // namespace
const Kernels &accelerated() {
#ifdef HB_AREA_X86
    constexpr auto name = "area-avx2-fma";
    constexpr auto precise = "precise-avx2-fma";
#else
    constexpr auto name = "area-neon";
    constexpr auto precise = "precise-neon";
#endif
    static const Kernels impl = {name, sum, reduce, filter, expand, blend, precise, project, pack};
    return impl;
}
} // namespace hb
#endif
