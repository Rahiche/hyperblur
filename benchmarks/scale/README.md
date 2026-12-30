# How many blur levels does a continuously varying radius need?

The minimum level counts are **7, 5 and 4** for worst interpolation error ≤ 1, 2 and 4 channel codes out of 255. Storing exact samples of the target instead requires **9, 7 and 5**. These results hold separately for the phase-balanced and normalized truncated Gaussian targets on the same 23×23 grid. The [benchmark guide](../../RESULTS.md#711-fewer-levels-for-continuous-blur) specifies adjacent interpolation by variance, fixed endpoints, and exact or nearest 8-bit blend weights. Changing the blending rule or restricting the input class can change the answer. Aliasing, output rounding and perceptual quality are separate questions.

## Browser comparison

[Between blur levels](https://rahiche.github.io/hyperblur/levels.html) uses the generated coefficient tables and an independent JavaScript implementation. It draws one original at 1920×1080 or 3840×2160, computes dense clamped block averages and filters those averages in double precision. Moving the glass or changing its width reuses the stored fields. Split and Error views additionally compute the direct requested kernel. The graph evaluates 301 widths with 8-bit blend weights. The numerical error view amplifies the field differences before 8-bit packing. The final canvas uses browser image scaling. This is a visual diagnostic, separate from the native GPU benchmark.

## Reproduce the proofs and check the data

Use Python 3.10+ from the repository root with assertions enabled. The first command verifies the published integer tables. The next two use integer bounds for all decisions. Floating-point printing at the end is for human readability.

```sh
python3 -B benchmarks/scale/generate.py --check
python3 -B benchmarks/scale/certificate.py
python3 -B benchmarks/scale/necessity.py
python3 -B benchmarks/scale/report.py
```

To repeat the optional fit, run `python3 -B benchmarks/scale/search.py` with NumPy 2.6.0 and SciPy 1.18.1. Append `--gaussian` for the second family. The deterministic candidate search starts from log-spaced widths and adjusts each interior width and one quartic coefficient per level. Numerical solvers may terminate at slightly different points. `banks.py` contains the accepted designs and the integer rounding rule. `generate.py` writes Dart, JavaScript and C++ tables. Verify changes with both proofs before comparing results.

## Native 4K experiment

Apple M3 on macOS with Xcode and the Metal SDK, or NVIDIA L4 with CUDA 12.4, from the repository root. Run each binary three times retaining stdout separately. The Apple script also compiles the binary. The L4 measurements used Google Cloud Run Jobs with one GPU and separate process launches.

```sh
mkdir -p build
benchmarks/scale/apple.sh > build/metal-scale.csv
mkdir -p build/scale
nvcc -O3 -arch=sm_89 -std=c++17 benchmarks/scale/nvidia.cu -o build/scale/nvidia
build/scale/nvidia > build/scale/nvidia.csv
```

The test uses the phase-balanced family only. It has nine banks. The fitted banks use 4, 5 or 7 filters. Controls are unmodified maximum-entropy filters with logarithmic spacing at 4, 5, 7, 9 or 12 levels and uniform width spacing at 8. For native control tables probability coefficients also use 24-bit fractional precision. Each renderer starts with four resident 3840×2160 RGBA8 inputs. The same procedural generator moves hard-edged color patches, checks and lines while a separate 8-bit map varies σ by pixel. No screen refresh throttling, UI, depth estimation, picture export or CPU readback enters the GPU timings.

1. Each input is reduced to a guarded 124×72 half-float grid. Spectral reads 16 bilinear 2×2 averages per cell. Dense covers the full tile with a 32-lane reduction. Each backend uses its own hardware rounding.
2. Two separable passes use 12 bilinear lookups per axis for the 23 taps and write half-float RGBA volumes. The host precomputes paired tap positions and a 256-entry table mapping width to an interpolated slice coordinate.
3. Each 4K pixel reads its width map, then a trilinear 3D texture sample reconstructs space and interpolates strength in a single texture instruction. The draw writes an opaque RGBA8 output.

Each process runs two shuffled warm-up rounds then 11 measured rounds. One measurement times 12 invocations, cycling through four images. The filter-only stage reuses an existing reduced grid. We use Metal command-buffer GPU timestamps or CUDA events. The report takes each process median, then the median across processes. Full-frame measurements include reduction.

## Raw records

Each [CSV](../results/scale) is one process. Record order is irrelevant. Cloud logs are sorted after removing logging prefixes. All quality checks run before timing.

* `T,bank,dense,stage,round,milliseconds` gives GPU time per invocation. Stage 0 runs both filters alone and is stored once under dense=0. Stage 1 includes reduction, stage 2 includes the final draw.
* `Q,bank,dense,input,meanAbsoluteError,peakAbsoluteError` compares RGB against a scalar double-precision reference that applies the exact requested kernel and bilinear interpolation to the downloaded GPU reduction. Each case checks 4,096 full-resolution pixel locations spanning all 256 width codes. The report averages per-input means across both reductions and takes the maximum observed peak. The C++ random number generator has a fixed seed per input. These samples include render-target and sampler errors. They cannot certify the hardware result on every image.

The scripts deliberately report filtering and final drawing separately. A smaller volume saves intermediate storage and filtering work. The final pass touches the same number of pixels with every bank.

## Motion and source reduction

Run `python3 -B benchmarks/scale/motion.py` for single-step changes in the continuous interpolation weight, and `python3 -B benchmarks/scale/overlap.py` for tracked translations of arbitrary bounded input on the five-level phase-balanced bank. The latter verifies that the bar patterns used by the Flutter and web tests match the extremal inputs. Use `--write` to regenerate both files after an intentional change. The reported integer results exclude hardware rounding and finite borders.

The second script uses a fixed rational candidate and a lower-bound witness. To find the candidate, minimize the maximum of the absolute-response sums over the single free parameter a. Each term is the absolute value of an affine function. Cutting planes from signs of active differences reduce this to a linear program. Equivalently use convex bisection on the subgradient. Verification requires neither a numerical solver nor the search history. The lower bound comes from two responses with opposite slopes at one output phase and displacement.
