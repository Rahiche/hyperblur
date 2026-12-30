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

## Sparse permutations and local preparation

The [finite certificate](minimax.cpp) uses only C++17, integer costs and assertions. It proves the minimum over all permutations under all column XOR shifts for the mixed-difference criterion in [§7.15](../../RESULTS.md#715-sparse-sampling-with-a-sharp-smoothness-bound). It verifies both control scores, enumerates the normalized minimizers of the mean and maximum together, and reproduces the tie break against the three earlier masks. The hardware tests and motion report use the selected tables directly.

```sh
mkdir -p build/scale
c++ -O3 -std=c++17 benchmarks/scale/minimax.cpp -o build/scale/minimax
build/scale/minimax
python3 -B benchmarks/scale/sparse_report.py
```

To regenerate the optional model rows with NumPy 2.6.0, SciPy 1.18.1 and Pillow 13.0.0, use `python3 -B benchmarks/scale/sparse_motion.py > build/scale/motion.csv`. Fonts and JPEG decoding can vary between systems. The two 1376×768 photos are cropped at native scale. All 14 inputs are 1280×704. Shift horizontally left with wrap by 0 through 31 pixels, extend by clamping at the visible edges, reduce, apply the endpoint filters and reconstruct bilinearly. Sample every eighth pixel from (224,192) through (1080,504), moving the sample positions with the content. Error is sparse minus dense in display codes at the same position and width. Delta is the current error minus the preceding error. For each frame and width save RMS and peak absolute error, the same statistics for delta after the first frame, and output mean. The report pools equal-size frames by mean square. The finite clamped borders affect some samples at σ 104.

To rerun the M3 measurements, build and run the Metal harness on macOS. Each suite uses its own separately shuffled order and three process launches. Keep stdout files separate. The archived `m3-sparse` runs restrict only the final draw, `m3-window` adds restricted preparation, and `m3-minimax` adds the selected permutation to that comparison.

```sh
for suite in sparse window minimax; do
  benchmarks/scale/apple.sh "--$suite" > "build/scale/m3-$suite-1.csv"
  for i in 2 3; do
    build/scale/atlas "--$suite" > "build/scale/m3-$suite-$i.csv"
  done
done
```

These suites fix the bank to fit5. In T and Q rows the third field selects spectral (0), dense (1), shuffled (2), eight (3), shifted reversal (4) or minimax (5). Stage 1 includes full reduction and both filters. Stage 2 includes the entire draw. Stage 3 restricts just the draw to the top 270 rows. Stage 4 restricts reduction and horizontal dispatch to 22 rows and vertical dispatch to 11 rows, then writes those same 270 rows. Q rows check the scalar reference on the same grid. In the last two suites S rows record method, input index, stage and number of pixels checked after comparing every byte with a full render. Each restricted check starts with buffers left over from another image. The harness stops on disagreement. Readbacks precede all timed work.

## Motion with known displacement or damage

[Proofs and results](../../RESULTS.md#717-a-local-area-budget-for-reuse) · [Kernel bindings](../../native/metal/README.md) · [Interactive timings](https://rahiche.github.io/hyperblur/benchmarks.html#updates)

Run from the repository root. The checker verifies the integer factorization for all 16 phase-balanced rows, exhausts tiny instances of the query problem, tests every signed displacement from 1 to 31 and checks the raw CPU and GPU files. Use Python 3.10 or later. To regenerate the website table from replacement measurements append `--write`.

```sh
python3 -B benchmarks/scale/update_report.py
mkdir -p build/scale
benchmarks/scale/updates.sh > build/scale/m3-updates-1.csv
for k in 2 3; do
  build/scale/updates > "build/scale/m3-updates-$k.csv"
done
for k in 1 2 3; do
  for step in 1 2 4 8 16 24 28 31; do
    build/scale/updates "$step" > "build/scale/m3-slide-$step-$k.csv"
    build/scale/updates "$step" vertical > "build/scale/m3-vertical-$step-$k.csv"
  done
done
```

The Metal suite requires macOS, Xcode, the Metal compiler and 32 lanes per SIMD group. In `m3-updates` an interior 32×32 area changes or the image shifts by one tile. `tile` refilters the grid, `halo` refilters just its affected neighborhood and `rank` directly applies the response to an anchored tile change. `bounded` and `rankBound` truncate support to five cells. The fixed map retains unchanged destination pixels. In `moving` every output pixel is drawn. The 32-pixel copy control compares against full bilinear reduction.

In `m3-slide` and `m3-vertical` the columns identify a fresh bilinear source average (`scroll`), exact integer sums (`exact`), sparse sampling (`minimax`), a matched two-image update (`slide`) or one-image shared strips (`strip`). `check` rows report the peak absolute channel difference, sum of absolute differences and count of differing channels relative to fresh integer reduction after a full draw. Both exact updates undergo another check of every guarded RGBA tile sum after 128 warm-up transports. `timing` rows give average GPU microseconds per invocation over 12 frames. `prepare` excludes the final draw. `radius` records the derived single-tile cutoff, used only by the two truncated methods. The study uses four resident test frames and precomputed displacement metadata. Real scenes require invalidation on any violation of the scroll model. Raw records live under `benchmarks/results/scale`.

## Independent damage and retained strip estimates

Run from the repository root on a Mac with Xcode and the Metal toolchain. The first command for each suite builds the binary. Repeat in separate processes on an idle machine. These commands write local copies under build.

```sh
mkdir -p build/scale
for suite in transport pan; do
  benchmarks/scale/"$suite".sh > "build/scale/$suite-1.csv"
  for i in 2 3; do
    "build/scale/$suite" > "build/scale/$suite-$i.csv"
  done
done
python3 -B benchmarks/scale/transport_report.py
python3 -B benchmarks/scale/pan_report.py
```

The reports validate the committed m3-transport-{1,2,3}.csv and m3-pan-{1,2,3}.csv archives and regenerate the site tables in memory for comparison. To add a separate measurement set, copy new logs to matching paths in benchmarks/results/scale, then run both checkers with `--write`. Do not combine machines within a set. The driver, kernels, bounds and resource requirements are linked in [native/metal](../../native/metal).

* Transport uses edits 0 for rigid movement, 1 for a changing fixed card, 2 for the card plus many independent blinking points, 3 for a validation-only cumulative change. A timing row averages 36 frames in microseconds. Check rows compare all output channels with a fresh integer reduction. For the stateful methods blockDelta is the maximum error in integer channel sums, budget is the largest outstanding count and carried counts cells with positive debt. Dense and minimax do not expose integer state. Their zero state columns are placeholders.
* Pan uses axes 0 and 1 for one-pixel horizontal and three-pixel vertical motion. Each timing sample averages 32 frames including four anchor builds. Rows with us equal to zero are quality checks. The columns peak and sum measure absolute differences against a fresh integer grid drawn through the same filter. Jump and squares give the maximum absolute and summed squared changes in signed error. Alpha is constant and the summary divides by RGB samples. Reference creation and CPU readbacks occur outside timing.
* Both use draw 0 for preparation through both filter axes and draw 1 for the entire output. Every timed input and width map resides on the GPU before submission. The screen is never read back during the timed batches.
