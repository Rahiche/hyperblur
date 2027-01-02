# HyperBlur CPU

Blur an interleaved RGBA8 or BGRA8 image with a configurable Gaussian standard deviation in physical pixels. This standalone C++17 implementation has a [C ABI](include/hyperblur.h), a reusable single-threaded plan and an allocation-free apply call. It requires only the C++ standard library. Flutter, image decoding, encoding and the optional comparators all live outside the library.

## Choosing a quality level

For a strict per-photo quality target, pass **`HYPERBLUR_PRECISE`** to `hyperblur_plan_create_ex`. In the [300-photo Intel rerun](../../benchmarks/results/cpu-precision), Precise matched or beat both ImageJ settings on every photo at σ16, 32, 48, 64 and 96. It was the fastest tested configuration that did so, **5.40× to 7.26× faster than standard ImageJ**. At σ64 it took 13.47 ms per 1344 × 864 image, compared with 90.59 ms for ImageJ and 1.06 ms for default. The maximum observed error over all five strengths was 0.500106 byte against a full-frame FP64 reference. These data apply to the tested opaque images and CPU build.

The ordinary plan constructor and one-shot call retain the faster default. Use those for throughput when you can tolerate a small loss in accuracy. The [precision protocol](../../benchmarks/cpu/photos/precision) provides the measurements, strict quality rules and instructions for retesting.

## Performance on three CPUs

The [300-photo Google Cloud study](../../benchmarks/results/cpu-dispatch) timed the three modes available at the time in one Release shared library via the C API. The new default was **1.42× to 3.06× faster than fitted** on decoded 1344 × 864 BGRA8 at σ16, 32, 48, 64 and 96. All 300 photos met the individual PSNR, p99 error and boundary tolerances at every strength on each CPU.

At **σ64**, median PSNR was 58.77 dB for default, 58.80 dB for fitted and 58.74 dB for the high-quality OpenCV pipeline. Times below are medians in milliseconds for decoded images. Ratios are paired speedups of default over the indicated implementation. JPEG ratios include full decoding, conversion and encoding. Each request used one CPU thread.

| CPU | Default ms | Fitted ms | vs fitted [95% interval] | JPEG vs fitted | vs OpenCV | JPEG vs OpenCV |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Intel | 0.92 | 1.51 | 1.64× [1.62–1.66] | 1.07× | 6.59× | 1.47× |
| AMD | 0.66 | 1.30 | 1.98× [1.95–2.00] | 1.06× | 6.53× | 1.38× |
| Arm | 1.34 | 1.92 | 1.42× [1.42–1.43] | 1.04× | 5.99× | 1.46× |

The faster optional grid at σ48 matched fitted on 208 of 300 decoded images under the same individual limits. At σ96 it matched 285. For close agreement with the previous version, use default. For its precise reconstruction, select fitted.

See the [new comparison with OpenCV and the Blender CPU loops](../../benchmarks/results/cpu-dispatch#same-session-opencv-and-blender-controls), the [earlier fitted study](../../benchmarks/cpu/photos) and the [previous Intel study with the specialized AVX2 implementation](../../benchmarks/results/cpu-contenders). Timings and quality apply to these configurations and images.

In a separate [Intel comparison with ImageJ and the other CPU contenders](../../benchmarks/results/cpu-rematch), default beat ImageJ by 24.50× to 63.26× under the aggregate quality limits. ImageJ had slightly higher median PSNR. A HyperBlur mode ranked first at every strength under the aggregate rule, and only at σ48 when every photo had to meet the individual ImageJ limits. Against the fixed-size AVX2 code on identical grids, default produced the same bytes and was 1.029× to 1.104× faster.

## Build and install

Run from the repository root with CMake 3.16 or newer. The default build is static. Set `-DBUILD_SHARED_LIBS=ON` for a shared library suitable for foreign-function interfaces.

```sh
cmake -S native/cpu -B build/cpu -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON
cmake --build build/cpu --config Release
(cd build/cpu && ctest -C Release --output-on-failure)
cmake --install build/cpu --config Release --prefix "$PWD/build/cpu-install"
```

Run `build/cpu/hyperblur_example` on single-configuration Unix builds. The [C example](examples/example.c) creates a black-to-red edge in an odd-sized, padded buffer and blurs it in place. Tests and example default to on for standalone builds. They can be disabled with `HYPERBLUR_BUILD_TESTS` and `HYPERBLUR_BUILD_EXAMPLE`.

A CMake consumer can use `add_subdirectory(path/to/native/cpu)` or point `CMAKE_PREFIX_PATH` at the installation prefix and use the installed package.

```cmake
project(MyApp LANGUAGES C CXX)
find_package(HyperBlur 0.1 CONFIG REQUIRED)
add_executable(my_app main.c)
target_link_libraries(my_app PRIVATE HyperBlur::hyperblur)
```

The exported target links the C++ runtime for a static consumer. When linking manually, use a C++ linker for the static library. For Windows DLL imports define `HYPERBLUR_SHARED` if using the header without the CMake target.

## Call from C or C++

```c
#include <hyperblur.h>

int blur_frame(int width, int height, const uint8_t *src, size_t src_stride,
               uint8_t *dst, size_t dst_stride) {
    return hyperblur_rgba8(width, height, 47.5, src, src_stride, dst, dst_stride);
}
```

For repeated frames, create a plan once per size, sigma and mode. Reuse it across frames with different row padding. Destroying a null plan is safe.

```c
hyperblur_plan *plan = NULL;
int status = hyperblur_plan_create(width, height, 64.0, &plan);
if (status == HYPERBLUR_OK) {
    status = hyperblur_apply(plan, src, src_stride, dst, dst_stride);
    /* Call hyperblur_apply again with the next frame. */
}
hyperblur_plan_destroy(plan);
```

The existing entry points now select the **default area filter** for wide blurs. Applications that need the previous fitted approximation, including its pixel rounding, can explicitly select `HYPERBLUR_FITTED`. Use `HYPERBLUR_FAST` for the optional coarser grids. Choose **`HYPERBLUR_PRECISE`** to minimize deviation from a rounded Gaussian at higher cost. The plan constructor accepts all four modes.

```c
hyperblur_plan *plan = NULL;
int status = hyperblur_plan_create_ex(width, height, 96.0, HYPERBLUR_PRECISE, &plan);
if (status == HYPERBLUR_OK) {
    const char *backend = hyperblur_plan_backend(plan); /* static string */
    (void)backend;
    status = hyperblur_apply(plan, src, src_stride, dst, dst_stride);
}
hyperblur_plan_destroy(plan);
```

`hyperblur_plan_backend` returns `area-avx2-fma`, `area-neon`, `area-portable`, `precise-avx2-fma`, `precise-neon`, `precise-portable`, `fitted`, `direct` or `copy`, and returns NULL for a null plan. The SIMD-enabled x86-64 build checks AVX2 and FMA support, including OS state support, before entering the vector kernels. AArch64 uses NEON. Other targets and builds configured with `-DHYPERBLUR_SIMD=OFF` use the portable implementations. Leave the compiler's target at the platform baseline when distributing one binary to different CPUs. The benchmark's `-march=native` build is host-specific.

- Pass four interleaved unsigned bytes per pixel. All four channels are blurred independently in their supplied color space. For opaque images set alpha to 255. For translucent graphics premultiply before blurring. The library performs no premultiplication, gamma correction or color conversion.
- Strides are positive byte distances between row starts, at least `4 * width`. A buffer must contain at least `(height - 1) * stride + 4 * width` bytes. The span must fit in `ptrdiff_t`. No alignment or tile-size multiple is required. Row padding stays untouched. Source and destination must be disjoint or have the same base address and stride. Arbitrary partial overlap is unsupported and cannot be detected reliably.
- Width and height are positive, each at most `INT32_MAX / 4`, with at most `INT32_MAX` total pixels. The plan owns temporary storage. Image memory remains caller-owned. Use separate plans for concurrent calls. Reusing a plan retains no history of image content in the result.
- Status codes are `HYPERBLUR_OK` (0), `HYPERBLUR_INVALID_ARGUMENT` (1) and `HYPERBLUR_OUT_OF_MEMORY` (2). `hyperblur_status_string` returns a static description. No exceptions cross the C boundary.

## Sigma, accuracy and cost

Sigma is continuous and finite from 0 through 1024. For a Blender-style radius, pass radius divided by three. A single parameter applies equally on both axes. All paths clamp to the actual outermost source pixels, including the padded portion of a partial tile.

Sigma below 0.01 copies the image. From 0.01 to below 16 all modes use the original direct, separable Gaussian, truncated at four sigma with a full FP32 intermediate. At 16 and above the following table gives the **input block width / output knot spacing** in pixels for the area paths. Both dimensions use the same settings. The fitted column gives its input block width.

| Sigma | Default | Fast | Fitted |
|---|---:|---:|---:|
| 16 to below 32 | 4 / 4 | 4 / 4 | 4 |
| 32 to below 48 | 8 / 8 | 8 / 8 | 8 |
| 48 to below 64 | 8 / 8 | 16 / 16 | 8 |
| 64 to below 96 | 16 / 16 | 16 / 16 | 16 |
| 96 to below 128 | 16 / 16 | 16 / 32 | 16 |
| 128 to 1024 | 32 / 32 | 32 / 32 | 32 |

**Precise reconstruction.** At σ ≥ 16, the spacing is `floor(sigma / 4)` pixels, so the five benchmark strengths use 4, 8, 12, 16 and 24. The vertical reduction distributes each input sample over eight knots. Horizontal filtering samples a five-sigma Gaussian at the knots, and the vertical filter works on the smaller grid. Each reconstruction phase uses eight Lagrange coefficients with a Gaussian correction, normalized to sum to one. Intermediates stay in centered FP32 until final rounding. The clamped outermost pixels get an extra check. When a boundary prediction is within 0.001 of a half-integer, the code recomputes that channel directly from the source using separable double-precision weights. This is a heuristic for ambiguous rounding. The results can still differ from a directly rounded Gaussian.

The main scratch buffers use `16 × (width × py + 2 × px × py)` bytes. For each dimension, round `ceil((length - 1) / spacing) + 9` up to a multiple of 16 to get `px` or `py`. The plan also owns coefficient tables and boundary scratch. Boundary work varies with content. All modes finish reading the source before writing any output, except the zero-blur copy which can operate in place without work.

**Area reconstruction.** Every source pixel contributes to a dense block mean. Guard cells preserve the outermost source rows and columns. For block width T and knot spacing U, the residual Gaussian variance in pixel units is `sigma² − T²/12 − U²/6`. Two separable passes transpose the reduced buffers to keep loads contiguous. Horizontal linear interpolation retains seven fractional bits. The final vertical blend reads just two such rows. A plan owns the reduced buffers, coefficient tables, column sums and these two rows. It finishes reading the source before writing output. The code supports unaligned, odd and partial rows. Floating-point contraction and rounding can produce small differences between backends.

**Fitted reconstruction.** The previous wide path uses residual variance `(sigma/T)^2 - 5/12 + 1/(12*T*T)` in grid cells and a tap radius of `ceil(4*sigma/T)`. It balances four filter phases and corrects the second moment. It evaluates a cubic vertically and reconstructs horizontal half-cell ramps with a discrete mean correction and three fractional bits. Tile sums and ramps use SSE2 or NEON where available. The [historical measurements](../../benchmarks/cpu/photos#three-cpu-comparison) and their fixed output hashes refer to this mode.

All wide paths approximate a Gaussian. Grid changes can cause small discontinuities. The photo study measured sigma 16, 32, 48, 64 and 96 on opaque images. Quality on other content, dimensions and strengths can differ. The direct path uses 16 bytes of temporary space per pixel and can be slower near sigma 16. Sigma zero needs no pixel scratch. Use ordinary round-to-nearest floating-point behavior without fast-math.

[MIT license](../../LICENSE)
