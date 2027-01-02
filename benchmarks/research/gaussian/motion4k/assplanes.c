// Wrapper only. Same original libass NEON blur and dither, faster handling
// of opaque RGBA input. Each bitmap is independent.
#include <arm_neon.h>
#include <dispatch/dispatch.h>
#include <stdint.h>
#include <string.h>
static void bands(int n, int count, void (^body)(int, int)) {
  if (n == 1)
    body(0, count);
  else
    dispatch_apply(n, DISPATCH_APPLY_AUTO, ^(size_t i) {
      body(count * i / n, count * (i + 1) / n);
    });
}
#define ARCH_AARCH64 1
#include "ass_bitmap.h"
extern void ass_shrink_horz16_neon(int16_t *, const int16_t *, size_t, size_t);
int assplanes(const uint8_t *x, uint8_t *y, int w, int h, double s, int n) {
  if (w % 16 || n < 1 || n > 8)
    return 1;
  BitmapEngine e = ass_bitmap_engine_init(ASS_CPU_FLAG_ALL);
  if ((void *)e.shrink_horz != (void *)ass_shrink_horz16_neon)
    return 1;
  Bitmap all[3] = {0};
  Bitmap *b = all;
  int ret = 0;
  for (int i = 0; i < 3; i++)
    if (!ass_alloc_bitmap(&e, b + i, w, h, false)) {
      ret = 2;
      goto done;
    }
  bands(n, h, ^(int start, int end) {
    for (int j = start; j < end; j++)
      for (int i = 0; i < w; i += 16) {
        uint8x16x4_t p = vld4q_u8(x + 4 * (w * j + i));
        for (int k = 0; k < 3; k++)
          vst1q_u8(b[k].buffer + j * b[k].stride + i, p.val[k]);
      }
  });
  int state[3] = {0};
  int *error = state;
  BitmapEngine *eng = &e;
  bands(n < 3 ? n : 3, 3, ^(int start, int end) {
    for (int i = start; i < end; i++)
      error[i] = !ass_gaussian_blur(eng, b + i, s * s, s * s);
  });
  for (int i = 0; i < 3; i++)
    if (error[i] || b[i].left > 0 || b[i].top > 0 || b[i].w + b[i].left < w ||
        b[i].h + b[i].top < h) {
      ret = 3;
      goto done;
    }
  bands(n, h, ^(int start, int end) {
    for (int j = start; j < end; j++)
      for (int i = 0; i < w; i += 16) {
        uint8x16x4_t p;
        for (int k = 0; k < 3; k++)
          p.val[k] = vld1q_u8(b[k].buffer + (j - b[k].top) * b[k].stride + i -
                              b[k].left);
        p.val[3] = vdupq_n_u8(255);
        vst4q_u8(y + 4 * (w * j + i), p);
      }
  });
done:
  for (int k = 0; k < 3; k++)
    if (b[k].buffer)
      ass_free_bitmap(b + k);
  return ret;
}
