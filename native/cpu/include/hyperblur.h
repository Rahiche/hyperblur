/* SPDX-License-Identifier: MIT */
#ifndef HYPERBLUR_H
#define HYPERBLUR_H

#include <stddef.h>
#include <stdint.h>

#if defined(_WIN32) && defined(HYPERBLUR_SHARED)
#if defined(HYPERBLUR_BUILD)
#define HYPERBLUR_API __declspec(dllexport)
#else
#define HYPERBLUR_API __declspec(dllimport)
#endif
#elif defined(__GNUC__)
#define HYPERBLUR_API __attribute__((visibility("default")))
#else
#define HYPERBLUR_API
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct hyperblur_plan hyperblur_plan;
typedef int hyperblur_status;
enum { HYPERBLUR_OK = 0, HYPERBLUR_INVALID_ARGUMENT = 1, HYPERBLUR_OUT_OF_MEMORY = 2 };

/* The default uses a fine area grid for wide blurs. FAST permits coarser
 * reconstruction at some strengths. FITTED retains the original spline path.
 * PRECISE prioritizes near-nearest-byte Gaussian output over throughput.
 * For sigma < 16 all modes use the same copy or direct Gaussian. */
typedef int hyperblur_mode;
enum { HYPERBLUR_DEFAULT = 0, HYPERBLUR_FAST = 1, HYPERBLUR_FITTED = 2, HYPERBLUR_PRECISE = 3 };

/* Positive axes <= INT32_MAX/4, at most INT32_MAX pixels. Sigma is the Gaussian
 * standard deviation in physical pixels, finite in [0,1024]. Sigma zero
 * copies the image. On failure *out is NULL. Use hyperblur_plan_destroy.
 * Each plan owns its workspace. Use separate plans on concurrent threads. */
HYPERBLUR_API hyperblur_status hyperblur_plan_create(int width, int height, double sigma,
                                                     hyperblur_plan **out);

/* Same as hyperblur_plan_create with an explicit quality/performance choice. */
HYPERBLUR_API hyperblur_status hyperblur_plan_create_ex(int width, int height, double sigma,
                                                        hyperblur_mode mode, hyperblur_plan **out);

/* Static backend identifier for diagnostics. Returns NULL for a null plan. */
HYPERBLUR_API const char *hyperblur_plan_backend(const hyperblur_plan *plan);

/* Four interleaved unsigned bytes per pixel (RGBA, BGRA, etc). All lanes
 * including alpha are filtered independently, without color conversion.
 * Supply premultiplied data for compositing. Edges replicate the nearest
 * source pixel. Strides are positive byte counts >= width*4. Row padding
 * is untouched. Buffers must be disjoint or identical with equal strides.
 * No allocation takes place in apply. */
HYPERBLUR_API hyperblur_status hyperblur_apply(hyperblur_plan *plan, const uint8_t *src,
                                               size_t src_stride, uint8_t *dst, size_t dst_stride);

HYPERBLUR_API void hyperblur_plan_destroy(hyperblur_plan *plan);

/* One-shot convenience wrapper with the same layout and ownership rules. */
HYPERBLUR_API hyperblur_status hyperblur_rgba8(int width, int height, double sigma,
                                               const uint8_t *src, size_t src_stride, uint8_t *dst,
                                               size_t dst_stride);

HYPERBLUR_API const char *hyperblur_status_string(hyperblur_status status);

#ifdef __cplusplus
}
#endif
#endif
