#pragma once
#include "area.h"
#include <algorithm>
#include <arm_neon.h>
#include <cstdint>
#include <dispatch/dispatch.h>
#include <memory>
template <class F> void bands(int n, int count, F body) {
  if (n <= 1) {
    body(0, count);
    return;
  }
  struct Task {
    F &f;
    int n, count;
  };
  Task task{body, n, count};
  dispatch_apply_f(n, DISPATCH_APPLY_AUTO, &task, [](void *p, size_t i) {
    Task &a = *static_cast<Task *>(p);
    a.f(a.count * i / a.n, a.count * (i + 1) / a.n);
  });
}
// The original NEON FIR from area_simd.cpp, partitioned by source columns.
// The same summation order, including FP32 tap precision, for both methods.
inline void fir(int n, const float *src, int pitch, float *dst, int dp,
                const hb::Axis &axis) {
  if (n <= 1) {
    hb::select_kernels().filter(src, pitch, dst, dp, axis);
    return;
  }
  bands(n, pitch / 8, [&](int begin, int end) {
    for (size_t i = 0; i < axis.size(); i++) {
      auto &tap = axis[i];
      for (int j = 8 * begin; j < 8 * end; j += 8) {
        auto p = src + 4 * (tap.first * pitch + j);
        float32x4_t v[8] = {};
        for (float weight : tap.weights) {
          for (int k = 0; k < 8; k++)
            v[k] = vfmaq_n_f32(v[k], vld1q_f32(p + 4 * k), weight);
          p += 4 * pitch;
        }
        for (int k = 0; k < 8; k++)
          vst1q_f32(dst + 4 * ((j + k) * dp + i), v[k]);
      }
    }
  });
}
inline void writebands(int n, const float *grid, int cw, int u, int w, int h,
                       uint8_t *y) {
  auto &ops = hb::select_kernels();
  bands(n, h, [&](int start, int end) {
    auto mem = std::make_unique<int16_t[]>(w * 8);
    auto top = mem.get(), bottom = top + 4 * w;
    auto expand = [&](int i, int16_t *p) {
      ops.expand(grid + 4 * i * cw, p, u, w);
    };
    int r = (start + u / 2) / u;
    expand(r, top);
    expand(r + 1, bottom);
    for (int j = start; j < end; j++) {
      int k = j + u / 2;
      if (j != start && k % u == 0) {
        std::swap(top, bottom);
        expand(k / u + 1, bottom);
      }
      ops.blend(top, bottom, y + 4 * j * w, 4 * w,
                (2 * (k % u) + 1) * (16384 / u));
    }
  });
}
