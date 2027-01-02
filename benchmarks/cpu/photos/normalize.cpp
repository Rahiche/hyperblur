// SPDX-License-Identifier: MIT
// Benchmark-only conversion control. No changes to the Blender filter.
#include <cstdint>

extern "C" void normalize4(const uint8_t *__restrict src, float *__restrict dst, int count) {
    for (int i = 0; i < count; ++i)
        dst[i] = src[i] / 255.f;
}
