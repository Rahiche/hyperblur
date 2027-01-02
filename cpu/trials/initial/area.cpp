// SPDX-License-Identifier: MIT
#include "area.h"
#include <algorithm>
#include <cmath>
#include <new>
#if defined(HB_AREA_X86) && defined(_MSC_VER)
#include <intrin.h>
#endif

namespace hb {
namespace {
using std::max;
using std::min;

int cells(int n, int step) { return (n + step - 1) / step; }
int pitch(int n) { return (n + 2 + 15) & ~15; }
size_t elements(size_t rows, size_t cols) {
    if (rows > SIZE_MAX / 4 / cols)
        throw std::bad_alloc();
    return rows * 4 * cols;
}

// T-wide box means are centered at (i+.5)*T. Sample the Gaussian at
// knots (k-.5)*U, extending the edge pixel outside the last padded block.
// Remove the box and linear reconstruction contributions to the variance.
Axis make_axis(int n, int t, int u, double sigma) {
    const double v = sigma * sigma - (t * t + 2 * u * u) / 12.;
    const double support = 4 * std::sqrt(v);
    const int last = cells(n, t) + 1;
    Axis axis(cells(n, u) + 2);
    for (size_t k = 0; k < axis.size(); ++k) {
        auto &tap = axis[k];
        const double center = (double(k) - .5) * u;
        int start = int(std::floor((center - support) / t - .5));
        int end = int(std::ceil((center + support) / t - .5));
        tap.first = max(0, start + 1);
        tap.weights.resize(min(last, end + 1) - tap.first + 1);
        double sum = 0;
        for (int i = start; i <= end; ++i) {
            double dx = (i + .5) * t - center;
            double weight = std::exp(-.5 * dx * dx / v);
            tap.weights[std::clamp(i + 1, 0, last) - tap.first] += float(weight);
            sum += weight;
        }
        for (float &weight : tap.weights)
            weight /= float(sum);
    }
    return axis;
}

void sum_columns(const uint8_t *const *rows, int count, uint16_t *dst, int bytes) {
    for (int j = 0; j < bytes; ++j) {
        unsigned v = 0;
        for (int k = 0; k < count; ++k)
            v += rows[k][j];
        dst[j] = uint16_t(v);
    }
}

[[maybe_unused]] void blocks(const uint16_t *src, float *dst, int count, int t, float scale) {
    for (int j = 0; j < count; ++j, src += 4 * t, dst += 4) {
        for (int c = 0; c < 4; ++c) {
            unsigned v = 0;
            for (int k = 0; k < t; ++k)
                v += src[4 * k + c];
            dst[c] = float(v) * scale;
        }
    }
}

[[maybe_unused]] void filter(const float *src, int pitch, float *dst, int dp, const Axis &axis) {
    for (size_t i = 0; i < axis.size(); ++i) {
        const auto &tap = axis[i];
        for (int j = 0; j < pitch; ++j) {
            float v[4] = {};
            size_t pos = 4 * (size_t(tap.first) * pitch + j);
            for (float weight : tap.weights) {
                for (int k = 0; k < 4; ++k)
                    v[k] += src[pos + k] * weight;
                pos += 4 * size_t(pitch);
            }
            for (int k = 0; k < 4; ++k)
                dst[4 * (size_t(j) * dp + i) + k] = v[k];
        }
    }
}

void expand_segment(const float *p, int16_t *dst, int u, int first, int count) {
    for (int i = 0; i < count; ++i)
        for (int k = 0; k < 4; ++k) {
            float slope = (p[k + 4] - p[k]) * (128.f / u);
            dst[4 * i + k] = int16_t(std::nearbyint(p[k] * 128.f + (first + i + .5f) * slope));
        }
}

[[maybe_unused]] void expand_row(const float *p, int16_t *dst, int u, int width) {
    for (int j = 0; j < width; p += 4) {
        int first = j == 0 ? u / 2 : 0;
        int count = min(width - j, u - first);
        expand_segment(p, dst + 4 * j, u, first, count);
        j += count;
    }
}

void blend(const int16_t *a, const int16_t *b, uint8_t *dst, int bytes, int f) {
    for (int j = 0; j < bytes; ++j) {
        int v = ((32768 - f) * a[j] + f * b[j] + 16384) >> 15;
        dst[j] = uint8_t((v + 64) >> 7);
    }
}

#if defined(HB_AREA_X86)
bool has_avx2_fma() {
#if defined(_MSC_VER)
    int info[4];
    __cpuid(info, 0);
    if (info[0] < 7)
        return false;
    __cpuidex(info, 1, 0);
    constexpr int mask = (1 << 27) | (1 << 28) | (1 << 12);
    if ((info[2] & mask) != mask || (_xgetbv(0) & 6) != 6)
        return false;
    __cpuidex(info, 7, 0);
    return (info[1] & (1 << 5)) != 0;
#else
    return __builtin_cpu_supports("avx2") && __builtin_cpu_supports("fma");
#endif
}
#endif

} // namespace

const Kernels &select_kernels() {
#if defined(HB_AREA_NEON)
    return accelerated();
#else
#if defined(HB_AREA_X86)
    if (has_avx2_fma())
        return accelerated();
#endif
    static const Kernels scalar = {"area-portable", sum_columns, blocks, filter, expand_row, blend,
                                   "precise-portable", nullptr, nullptr};
    return scalar;
#endif
}

Area::Area(int width, int height, int step, int spacing, double sigma)
    : ops(select_kernels()), w(width), h(height), t(step), u(spacing), nx(cells(w, t)),
      ny(cells(h, t)), aw(pitch(nx)), bh(pitch(cells(h, u))), cw(pitch(cells(w, u))),
      x(make_axis(w, t, u, sigma)), y(make_axis(h, t, u, sigma)), a(elements(ny + 2, aw)),
      b(elements(aw, bh)), c(elements(bh, cw)), sums(elements(nx, t)), lines(elements(2, w)) {}

void Area::reduce(const uint8_t *src, size_t stride) {
    const int bytes = 4 * w, whole = bytes & ~31;
    for (int i = 0; i < ny + 2; ++i) {
        const int count = (i == 0 || i == ny + 1) ? 1 : t;
        const uint8_t *rows[32];
        for (int k = 0; k < count; ++k)
            rows[k] = src + size_t(std::clamp((i - 1) * t + k, 0, h - 1)) * stride;
        ops.sum(rows, count, sums.data(), whole);
        if (whole != bytes) {
            for (int k = 0; k < count; ++k)
                rows[k] += whole;
            sum_columns(rows, count, sums.data() + whole, bytes - whole);
        }
        for (size_t j = bytes; j < sums.size(); ++j)
            sums[j] = sums[j - 4];
        float *row = a.data() + 4 * size_t(i) * aw;
        for (int k = 0; k < 4; ++k) {
            row[k] = float(sums[k]) / count;
            row[(nx + 1) * 4 + k] = float(sums[bytes - 4 + k]) / count;
        }
        ops.reduce(sums.data(), row + 4, nx, t, 1.f / (t * count));
    }
}

void Area::expand(int i, int16_t *row) {
    const float *p = c.data() + size_t(i) * cw * 4;
    ops.expand(p, row, u, w & ~1);
    if (w & 1) {
        const int k = w - 1 + u / 2;
        expand_segment(p + 4 * (k / u), row + 4 * (w - 1), u, k % u, 1);
    }
}

void Area::apply(const uint8_t *src, size_t ss, uint8_t *dst, size_t ds) {
    reduce(src, ss); // Finish reading the source before any in-place writes.
    ops.filter(a.data(), aw, b.data(), bh, y);
    ops.filter(b.data(), bh, c.data(), cw, x);
    // Only the two adjacent Q7 rows are needed to reconstruct a scanline.
    const int bytes = w * 4, whole = bytes & ~31;
    int16_t *top = lines.data(), *bottom = top + bytes;
    expand(0, top);
    expand(1, bottom);
    for (int i = 0; i < h; ++i) {
        int k = i + u / 2;
        if (k % u == 0) {
            std::swap(top, bottom);
            expand(k / u + 1, bottom);
        }
        const int f = (2 * (k % u) + 1) * (16384 / u);
        uint8_t *row = dst + size_t(i) * ds;
        ops.blend(top, bottom, row, whole, f);
        if (whole != bytes)
            blend(top + whole, bottom + whole, row + whole, bytes - whole, f);
    }
}
} // namespace hb
