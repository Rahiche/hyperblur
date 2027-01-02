# Methods, comparison limits and replay

[Findings](README.md) · [Machine-readable measurements](results/) · [Generated summary](results/summary.txt)

## Target and cost

One Apple M3 Mac, 8 GB, macOS 26.3, Apple Clang 17. One unpinned CPU thread, no GPU. The [six photo sources](../published/gallery.txt) were decoded offline and cropped centrally without resizing. Input and output are distinct full RGBA8 buffers. The target acts on encoded channels, with opaque alpha on all photographs. It uses the normalized sampled exponential from −5σ through +5σ, replicated endpoints, two separable passes, and floor(value + 0.5) once at output. A matching photo has **zero differing RGB bytes**. A miss is an absolute error above 0.500000001. The distinction matters on near ties. OpenCV's conversion can use a different tie rule. Report the observed bytes.

[Measure](measure.py) includes binding, plan, work allocation, corrections, packing, teardown and any triggered fallback. Exclude file I/O, input and output allocation, verification and display. Two warm visits per job then shuffle all method-image pairs each round. Each call uses a new plan except Halide, which is allowed to retain preparation, compiled code and planar buffers. Sample every output. Hash whole warm and final outputs and save final bytes outside the timed region. The timing CSV's SHA is the checked case digest, not a hash computed inside every timed visit. The two final primary launches have four timed visits per method and image. Three for witness and dense-pattern tests. Medians are taken per image and then across images. P95 and maxima pool all visits. Ratios are paired within the same launch. Other comparisons have their own files and visit counts. The runs were iterative and the comparison choices exploratory.

[Score](score.py) checks saved images and hashes against [padded line transforms in SciPy FP64](../quality.py), cross-checked by independent spatial sums on a 17 × 19 grid including the corners. The 4K rounded references reproduce the [previous hashes and interval audits](../published/results/direct.csv). On synthetic noise and border controls with nonconstant alpha, error columns score RGB only. The photographed and adversarial input paths require opaque alpha. Full [regression](regression.py) covers both Berkeley splits and σ32/96 crops. [Variant scoring](full.py) checks the entire nonconstant plane, verifies the other channels and cross-checks each chosen byte against a direct source sum and an earlier FFT render. The [stroke tests](cutoff.py) score one designated channel at a single point per image. They deliberately select near-half values with an input patch. They are not natural image frequency estimates.

## Upstream implementations

Code is fetched into scratch, hash checked and compiled unmodified. The drivers in this directory are ours. The labels refer to CSV filenames or the mode column.

| Method | Scope | ms | Different RGB bytes |
|---|---|---:|---:|
| [Studio Accurate](results/last_642317.csv) | 6 × 4K σ64 | 25.14 / 25.57 | 0 |
| [vDSP FFT, local overlap-save driver](../published/rivals.cpp) | same | 361.76 / 363.08 | 0 |
| [OpenCV 4.10 FP64, op6](results/cvall.csv) | same | 1168.28 | 0 |
| [libass 0.17.4, native exterior](results/main_13363.csv) | same photos, unmatched edges | 20.99 / 21.17 | 60,456,897 |
| [libass with 384-pixel replicated halo](results/main_77719.csv) | same | 29.37 / 29.37 | 37,363,343 |
| [SlidingConv automatic radius, X tile 128](results/tileAuto.csv) | same photos, native mirror | 120.05 | 128,652,525 |
| [SlidingConv order 3, radius 220](results/loop3.csv) | same, halo 224 | 234.21 | 2,514,928 |
| [SlidingConv order 9, radius 320](results/loop9.csv) and [repeat](results/loop9b.csv) | same, halo 320 | 469.48 / 476.12 | 247,378 |
| [SlidingConv order 9, X tile 128](results/tile9.csv) | same, halo 320 | 719.77 | 188,784 |
| [Studio Accurate](results/hd3.csv) | 2 × 1080p σ64 | 6.85 | 0 |
| [OpenCV GaussianBlur FP64, op0](results/cvgauss.csv) | same HD | 3214.12 | 0 |
| [OpenCV op6](results/external.csv) | same HD | 313.60 | 0 |
| [IPOL Deriche 4 / VYV 5](results/external.csv) | same HD | 343.73 / 490.20 | 580,454 / 200,760 |
| [Studio Accurate](results/crop3.csv) | 2 × 256² σ32 | 0.51 | 0 |
| [IPOL FIR and OpenCV op6](results/small.csv) | same small | 384.92 / 10.20 | 0 / 0 |
| [SlidingConv stock schedule](results/stock.csv) | same small, native mirror | 0.72 | 179,420 |
| [Stock schedule, radius 110 and halo 112](results/stockpad.csv) | same small | 2.73 | 2,975 |

**Fukushima Lab.** [Project](https://fukushimalab.github.io/SlidingConv/) · [Code revision](https://github.com/fukushimalab/SlidingConv/tree/4fed0db437d4dcfe1f704ecc1d9d99286ce0a230) · [Harness](sliding.cpp). Halide 12.0.1 arm64 CPU JIT with HL_NUM_THREADS=1. The original demo uses one grayscale plane. Here the same normalized FP32 Gaussian callback serves three planes, with normalization sums cached per radius. DCT5 with coefficient optimization. Their [radius search](https://github.com/fukushimalab/SlidingConv/blob/4fed0db437d4dcfe1f704ecc1d9d99286ce0a230/src/computeSlidingFunc.cpp#L1867-L1885) ends at 60, even at σ64. Automatic radius is a stress case outside the demonstrated scale. The strong configurations set a radius explicitly, clamp-pad the source, and crop before packing.

[The default CPU schedule](https://github.com/fukushimalab/SlidingConv/blob/4fed0db437d4dcfe1f704ecc1d9d99286ce0a230/src/SlidingConvSchedule.cpp#L13-L28) unrolls half a row in X. At 4K plus the 320 halo this is 2,240 positions. An initial run ran out of stack. With a 128 MiB stack the attempted full unroll still had no first image after more than 400 seconds, so it was stopped. This is a setup problem, not a frame time. **No stock 4K timing is claimed.** The tile runs call the automatic schedule then set its X tile to 128. The loop runs reproduce that schedule with half-row tiles and omit X unrolling, retaining Y vectorization. Two 256² cases used the untouched schedule. Every run keeps both warm iterations, including first compilation, in its CSV. The table uses warmed total time. The order-nine loop kernels alone took 449.38 / 455.75 ms. We also record sampled checksums for every visit, check them across visits, check finite floats on the final iteration and score the complete final byte buffers. The [Otsuka et al. hardware benchmark](https://fukushima.web.nitech.ac.jp/paper/2020_vcip_otsuka.pdf) motivates that algorithm family. The library and schedule here do not reproduce the baseline’s exact hardware or instruction stream.

**libass.** [Cascade source](https://github.com/libass/libass/blob/0.17.4/libass/ass_blur.c#L26-L39) · [Wrapper](ass.c). Homebrew 0.17.4 static archive SHA-256 7a0f8fd7d3b0a3186eaea41d69bd53fd3a2cb8941b0668ffebc201b19062ac45. The adapter checks dispatch against the actual NEON shrink symbol, supplies variance σ², and processes three single-channel bitmaps, adjusting their returned offsets. The native exterior is transparent. Padding in the second run approximates replicated edges. Both disagree on 19,270,567 interior bytes after excluding 384 pixels on every side. This is a fast subtitle mask renderer with its own precision and quantization choices.

**IPOL and OpenCV.** [Pascal Getreuer's survey and source](https://www.ipol.im/pub/art/2013/87/) · [OpenCV dispatch](https://github.com/opencv/opencv/blob/4.10.0/modules/imgproc/src/filter.dispatch.cpp#L1463) · [Driver](external.cpp). IPOL code is Getreuer's implementation of the surveyed filters. It is not the original researchers' optimized SIMD code for each recurrence. Use double, three planes and 5σ clamp padding before the native symmetric boundary. The small FIR verifies its selected radius exactly. The recursive results include any numerical conditioning problems of these implementations. OpenCV release core and imgproc, NEON, optimized dispatch on, one thread. op6 uses getGaussianKernel and two filter2D calls in FP64 with BORDER_REPLICATE. op0 is GaussianBlur with the same full support. Both operate on converted RGBA and round back. Large ratios against direct filtering measure the cost of that implementation at this support. I did not locate a runnable release of the [2024 SIMD study](https://www.mdpi.com/2076-3417/14/11/4664) authors' specific optimized kernels. The [earlier guarded DCT](../published/README.md) matched these 4K results around 213 ms, but was a local implementation with added correction.

## How to read the prototype

[Private generation](generate.py) only modifies scratch copies of the earlier experiment. The main constants below are empirical. Inputs never select a method by image identity.

- 16 widens every margin. It passes the first challenge but costs roughly 117 ms at 4K. Modes 17–23 test thresholds on the mean absolute second difference of per-axis projected profiles. Mode 18 fixes the originals but misses 11/90 variants. Modes 24–31 average perpendicular to each axis before measuring variation. [Development trials](results/variants.csv)
- 32 adds contiguous per-channel grids without the risk detector. 33–39 combine that layout and different gates. 37 passed development then failed one of 120 additional constructed points. Mode 43 uses a lower threshold at σ32, increases its minimum margin and stops dense corrections earlier. Two low-contrast failures out of 40 motivated the relative criterion in 47. On 100 fresh low-contrast points, 43 missed three and 47 zero. [New test](results/newweak.csv)
- 55 extends 47. Average transverse profiles of three σ-sized tiles in ratio 1:2:1. Average the absolute axial second difference over three successive tiles. The score is the larger axis. Where its square exceeds 0.81 times one plus the mean of the nine local within-tile variances, raise it to at least 1440/σ. For a candidate, take the maximum at its tile and at four tiles five σ away. Activate at 960/σ, or 384/σ at σ32. The gain is min(1, score × σ / 3600), with a 0.375 minimum at σ32. In active areas the coarse, intermediate and final screen widths at σ64 are 154, 76 and 30.47 microcodes times gain. Ordinary widths are 12, 5 and 1.5. [Exact code](planar.py) · [Small scale](boost.py) · [Relative criterion](normalized.py)
- In ordinary regions, within 0.0008/σ of a half at stride eight, [test](thin.h) samples along the four moving bands. Each axial profile sums three transverse samples at −σ, 0, σ. If any absolute second difference reaches 288, escalate and allow the same 0.0008/σ margin at stride four. The earlier [pair test](jump.h) ignored jumps away from the exact endpoint. [Projected errors](results/locator.txt) illustrate why widening the last gate can help. All paths retain a direct fallback near the final interval limit.
- [55 vs 57](edge.py) changes only the final evaluator under identical checks. A negative enhanced counter means the budget or density test rerendered the whole image with vDSP. In this case the first counter is a cap sentinel and cannot be interpreted as actual work. Versions 41, 45, 49 and 53 are earlier direct controls.



## Replay

Run here on Apple Silicon with Xcode command line tools. The minimal path needs Python 3 with the earlier pinned packages. Use normal Python, with assertions enabled. The CLI writes a **new** PNG, with opaque input, dimensions 2–8192 and σ in 32, 48, 64, 80, 96.

```sh
work=$(mktemp -d)
python3 -m venv "$work/env"
. "$work/env/bin/activate"
python3 -m pip install -r ../requirements.txt
export PYTHONPATH=../published:../challenge:.. PYTHONDONTWRITEBYTECODE=1
bash ../published/build.sh "$work/previous"
bash guard.sh "$work/previous" "$work" edge
python3 render.py "$work" rounding.png "$work/render.png" --sigma 64
python3 audit.py
python3 report.py | diff - results/summary.txt
shasum -a 256 -c source.sha256
shasum -a 256 -c results.sha256
```

A full replay uses `bash replay.sh "$work/replay"`. It requires the Apple Silicon Homebrew libass 0.17.4 static build with freetype, harfbuzz, fribidi and libunibreak, the pinned public downloads in [dependencies.sh](dependencies.sh), pip access for scratch CMake, the gallery and Berkeley data. Allow several GB and substantial CPU time. It rebuilds the author implementations, including OpenCV, and writes all new products under scratch. Source images and third-party libraries are not redistributed here. The scripts were run in stages. A separate clean build of the selected kernel reproduced the witness and checkerboard outputs. [ASan and UBSan](results/sanitizer.txt) covered 800 plans including 400 padded misaligned prototype plans run twice. Timings will vary. No performance claim applies to the UI timing or to GPUs.
