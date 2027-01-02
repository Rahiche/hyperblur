# Wide CPU blur contenders

**Historical study.** The measured library used the fitted path, now available as `HYPERBLUR_FITTED`. The [AVX2 and NEON study](../../../results/cpu-dispatch) compares the new default with that implementation in the same runs.

[Current HyperBlur vs ImageJ and all contenders](../../../results/cpu-rematch) · [Results](../../../results/cpu-contenders) · [Calibration rules](selection.py) · [Runner](bench.py) · [Recompute](analyze.py) · [Separate Intel, AMD and Arm study](..)

This experiment asks whether another implementation can process the same 1344 × 864 photos at comparable fidelity in less time. It measures a separate, decoded-only session on one Intel Cascade Lake VM. It includes new measurements of the Release CPU library and the frozen OpenCV control. No time is copied from the earlier sessions.

## Implementations and timing boundaries

All methods receive the same opaque RGB values from the hash-checked Q95 input. They filter in byte-value space and return materialized, full-size results. The test scores the three color channels against an unrounded Gaussian target. Time excludes image decoding, plan or graph creation, restoring in-place inputs, scoring and disk I/O. Conversions required by each timed API are specified below. The in-place and planar methods have favorable timing boundaries. They may cost more in an application that starts and ends with interleaved bytes.

| Record | Implementation | Timed operation |
|---|---|---|
| `hb` | [HyperBlur C API](../../../../native/cpu) | Packed BGRA8 to BGRA8 with a reused Release plan. The x86 pixel kernels use SSE2 intrinsics. |
| `qT` | [OpenCV](../run.py) 5.1.0.95 with IPP | Packed BGRA8 area reduction by T, edge guards, compensated float Gaussian, padded float enlargement and byte conversion. Frozen T of 4, 8, 16, 16, 16 in sigma order. |
| `imagej`, `imagej-tight` | [ImageJ 1.54p GaussianBlur](https://github.com/imagej/ImageJ/blob/v1.54p/ij/plugin/filter/GaussianBlur.java) via [PhotoBlur.java](PhotoBlur.java) | The real ColorProcessor method on packed Java RGB ints. Includes its three float conversions, directional reduction, blur, expansion and packing. Accuracy 0.002 is the color default, 0.0002 the tighter setting. The Java clock excludes JVM startup and JPype transfers. |
| `fast`, `next`, `stack`, `boxes` | [libblur 0.24.5](https://docs.rs/libblur/0.24.5/libblur/) via [Rust adapter](adapter.rs) | Four channels, single-thread policy, default SIMD plus the AVX-512 feature, native release compilation. In-place Fast Gaussian, Fast Gaussian Next and Stack Blur, plus out-of-place three-box Gaussian. |
| `ff1`, `ff6` | [FFmpeg 7.1.6 gblur](https://github.com/FFmpeg/FFmpeg/blob/n7.1.6/libavfilter/vf_gblur.c) and [x86 dispatch](https://github.com/FFmpeg/FFmpeg/blob/n7.1.6/libavfilter/x86/vf_gblur_init.c) | One or six recursive steps on three prepared GBRP8 planes through libavfilter. Timed from submitting a writable frame to receiving its output, including graph dispatch. CPU detection verified AVX2 availability. We did not trace the selected assembly instruction path. |
| `vyv` | [CImg 3.5.5](https://github.com/GreycLab/CImg/blob/v.3.5.5/CImg.h) via [recursive.cpp](recursive.cpp) | Young–van Vliet recursion on three float planes with Neumann boundaries. Only `CImg<float>::blur(sigma, 1, true)` is timed. Preparing float planes and rounding to byte outputs are free for this control. |
| `areaTxU` | [Independent AVX2/FMA baseline](pyramid.cpp) | Packed BGRA8 to BGRA8 with a reused plan. This experiment's own specialized implementation. It is neither part of the public library nor a named third-party product. |

**Blur strength matters.** The width check uses the 10–90% step spread divided by 2.563103, measured in both axes at eight phases. ImageJ and CImg take sigma directly. For libblur the triangular width gives `round(2.318σ)` for fast and one less for stack. Next uses an odd three-box width `2σ − 1` to avoid a half-pixel displacement. Boxes takes sigma directly. FFmpeg uses 1.126σ for one step to compensate for a Laplacian step profile, and 1.03σ for six steps as a near-Gaussian width adjustment. The measured widths and errors decide acceptance even if the parameter name suggests a Gaussian. We keep each implementation's edge handling, requesting clamps when available. Repeated filtering can change the effective boundary condition. See [Getreuer's survey](https://www.ipol.im/pub/art/2013/87/) for the distinction between box and recursive approximations.

**The specialized native challenger** averages every T × T block, retains separate source-edge averages, evaluates separable Gaussian weights directly on knots spaced U pixels apart and bilinearly reconstructs bytes. Its residual variance is `σ² − T²/12 − U²/6`, compensating for reduction and interpolation. It uses transposed intermediate buffers, SIMD multiply-adds, seven fractional bits after horizontal interpolation and a packed integer vertical blend. There are no phase-balanced taps, cubic splines or corrected ramps. It assumes this study's tightly packed, divisible dimensions and a restricted set of spacings. The [independent check](check_area.py) compares all pixels on a seeded synthetic image with noise, steps and colored edges against float64 matrix multiplication and bilinear interpolation. This check isolates implementation errors. Photo scores still use the independent full-resolution Gaussian.

**Coverage.** These choices span color-aware reduced filtering, optimized boxes, recursion and native multiresolution filtering. For example [libass](https://github.com/libass/libass/blob/master/libass/ass_blur.c) uses a multiscale algorithm on subtitle masks. Running it with zero extension on a single mask would change the color workload and boundary conditions. No result is claimed for that library, untested CPU builds, another SIMD implementation, GPU pipelines or a global leaderboard.

## Protocol and decision rules

- Use the same [manifest](../../../results/cpu-photos/manifest.csv) and [reference](../run.py) as the [original study](../#measurement-protocol). OpenCV and BLAS get one thread, OpenCL is off. Four processes each pin to one physical core. Each has a JVM with one active processor, ImageJ threads set to one, serial GC and blocking JIT compilation. Each worker runs 16 Java warmups and a complete untimed warmup photo before scoring.
- Shuffle strengths, then method order for each repetition, with seed 721223 plus manifest index. Use two repetitions on each of 30 calibration photos and three on each of 300 distinct held-out photos. Repeat 15 of those with one worker at σ16 and σ64. No timing from that control enters the main comparison.
- [Selection](selection.py) tries 27 area grid/strength combinations and keeps the fastest overall, the two fastest calibration matches if available, and the same-spacing grid corresponding to OpenCV at each sigma. Duplicate configurations count once. Every fixed external control is retained regardless of its calibration performance. Save selection before evaluation. The report recomputes this choice solely from calibration and width records.
- The original aggregate rule requires both methods' mean absolute relative width error ≤3% and worst ≤5%, absolute median paired PSNR difference ≤0.5 dB, 90th percentile absolute gap ≤1.5 dB, median absolute p99 error difference ≤0.25 and median absolute edge RMSE difference ≤0.25 byte. Require a pass on calibration and evaluation.
- A second directional rule allows more accurate rivals. It applies the same bounds to signed losses of the rival instead of absolute gaps. Positive PSNR loss means HyperBlur minus rival. Positive error loss means rival minus HyperBlur. This is a tolerance check against a specified reference, without a perceptual study or a statistical noninferiority claim.
- Compare median per-photo rival time divided by HyperBlur time. Values below one favor the rival. Resample 300 paired photo ratios 4,000 times with seed 651079 for percentile 95% intervals. They cover photo variation on this host, without correction for multiple comparisons. The [result directory](../../../results/cpu-contenders) includes strict per-image sensitivity, timing wins and raw repetitions.

## Replay on a compatible Linux x86-64 CPU

For an exact replay or a source-hash check, first follow the [earlier revision instructions](../dispatch#earlier-source-revision) in a temporary copy. The original commands use the default constructor, which now selects the area filter for wide blurs. Archived timing and quality analysis without `--check-sources` still works in the current tree.

Use an AVX2 and FMA machine with at least four cores. Tested with Debian 13, Clang 19.1.7, CMake, Ninja, OpenJDK 21, Rust 1.92, FFmpeg 7.1.6 development libraries (`libavfilter-dev` and `libavutil-dev`), curl and Python 3.13.5. Supply the [DIV2K archive](https://data.vision.ee.ethz.ch/cvl/DIV2K/DIV2K_train_HR.zip) locally. Run from the repository root. The build script verifies ImageJ and CImg downloads and uses Cargo's lockfile. All dependencies, binaries and generated files stay outside the native library.

```sh
d=benchmarks/cpu/photos/contenders
work=$(mktemp -d)
python3 -m venv "$work/env"
. "$work/env/bin/activate"
python -m pip install -r "$d/../requirements.txt" JPype1==1.8.1
bash "$d/build.sh" "$work/build"
python -u "$d/bench.py" --build "$work/build" \
    --archive /path/to/DIV2K_train_HR.zip --out "$work/results"
python "$d/check_area.py" "$work/build/pyramid.so" "$work/results/settings.json"
```

Use the [archived file list](../../../results/cpu-contenders/sources.sha256) to record local hashes and generate a fresh report at the measured source revision.

```sh
awk '{ print $2 }' benchmarks/results/cpu-contenders/sources.sha256 | \
    xargs sha256sum > "$work/results/sources.sha256"
python "$d/analyze.py" --data "$work/results" --write --check-sources
```

The optional adapters do not incorporate external code into the CPU library. Use the upstream terms for external dependencies, including CImg's CeCILL or CeCILL-C licensing, libblur's Apache 2.0 or BSD 3-Clause licensing and the license of the chosen FFmpeg build.
