// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstdint>
#include <vector>

#if !defined(HB_PORTABLE)
#if defined(__aarch64__) || defined(_M_ARM64)
#define HB_AREA_NEON
#elif (defined(__x86_64__) || defined(_M_X64)) &&                                                  \
    (defined(__GNUC__) || defined(__clang__) || defined(_MSC_VER))
#define HB_AREA_X86
#endif
#endif

namespace hb {
struct Tap {
    int first;
    std::vector<float> weights;
};
using Axis = std::vector<Tap>;

// Kernels receive only complete vector-sized spans. Common code handles
// right/bottom clamp, guard cells and partial or unaligned output rows.
struct Kernels {
    const char *name;
    void (*sum)(const uint8_t *const *, int, uint16_t *, int);
    void (*reduce)(const uint16_t *, float *, int, int, float);
    void (*filter)(const float *, int, float *, int, const Axis &);
    void (*expand)(const float *, int16_t *, int, int);
    void (*blend)(const int16_t *, const int16_t *, uint8_t *, int, int);
    const char *precision_name;
    void (*project)(const uint8_t *, size_t, float *, int, int, const Tap &);
    void (*pack)(const float *, int, uint8_t *, int, const float *);
};
#if defined(HB_AREA_NEON) || defined(HB_AREA_X86)
const Kernels &accelerated();
#endif

const Kernels &select_kernels();

class Precision {
    const Kernels &ops;
    const int w, h, step, px, py;
    Axis project_y, blur_x, blur_y, expand_x, phases;
    std::vector<float> rows, grid, transposed;
    std::vector<double> kernel, tail, projection;
    std::vector<uint8_t> edges;
    void perimeter(const uint8_t *src, size_t ss);

  public:
    Precision(int width, int height, double sigma);
    const char *backend() const { return ops.precision_name; }
    void apply(const uint8_t *src, size_t ss, uint8_t *dst, size_t ds);
};

class Area {
    const Kernels &ops;
    const int w, h, t, u, nx, ny, aw, bh, cw;
    Axis x, y;
    std::vector<float> a, b, c;
    std::vector<uint16_t> sums;
    std::vector<int16_t> lines;

    void reduce(const uint8_t *src, size_t stride);
    void expand(int i, int16_t *row);

  public:
    Area(int width, int height, int step, int spacing, double sigma);
    const char *backend() const { return ops.name; }
    void apply(const uint8_t *src, size_t ss, uint8_t *dst, size_t ds);
};
} // namespace hb
