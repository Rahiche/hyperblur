# HyperBlur performance and image quality

[Implementation](#4-implementations) · [Metal and Flutter timings](#5-results) · [Raw measurements](benchmarks/results/comparisons) · [Run the benchmarks](doc/BENCHMARKS.md)

## Choosing a rendering path

A wide blur can tolerate considerable spatial approximation. A one-pixel line that vanishes as a window moves is harder to accept. We study a specific operating point, a 32×32 reduction tile and a target Gaussian standard deviation of 64 source pixels. The sampler uses sixteen disjoint 2×2 averages per tile. Each tile integrates every additive row/column signal and every polynomial of total degree at most three exactly. Sixteen complementary placements repeat over a 4×4 grid of tiles. A constrained separable filter makes the resulting **interior response to any repeated 32×32 texture equal to its mean** in real arithmetic. This is a statement about a periodic input class. It gives no bound on arbitrary images.

On an Apple M3, full 3840×2160 output took 0.966 ms for HyperBlur with clamped source borders, 1.266 ms for a similarly filtered dense reduction, and 1.534 ms for MPSImageGaussianBlur. Mean RGB PSNR over four synthetic frames was 54.85, 56.30 and 56.84 dB respectively. A simpler bit-reversal permutation outscored our method on both photographs. On a constructed 128-period image our sparse estimate fails completely. We give the failure, a lower bound on the sample count for preserving every row, and a separate Flutter frame experiment. The comparison holds the number of lookups fixed while changing the footprint and filter constraints.

A follow-up search over 483,840 layouts improves the original sampler on five of six development stills, with mixed results in motion. A separate reconstruction method preserves the average of each aligned 16×16 block of the direct cubic image in exact arithmetic. Its predicted maximum interior reconstruction deviation for the matched filter is below one 8-bit level. It reduced 4K CPU time by about a factor of three on Apple Silicon and x86-64 and reduced full-output GPU time on an NVIDIA L4 by 46% relative to direct cubic. Plain interpolation was similarly fast. The correction reduced its deviation from cubic. In a live full-resolution macOS particle demo the package used less Flutter raster time than a shared backdrop filter. In a separately calibrated image export test on the Mac and a physical Pixel 9 Pro, the built-in Flutter image filter consistently finished sooner.

For eight blur strengths over a moving, full-resolution background, a shared atlas reached 50.8 Flutter frames/s on a physical Galaxy A14 5G versus 28.0 for image filters applied to the original. Reusing the dense grid and batched draw with engine filters reached 48.7. This limits attribution to the custom filter. A dense version avoided both tested pattern failures.

For continuous widths from 48 to 104 pixels we determine the minimum number of stored levels for two target families on the reduced grid, a phase-balanced filter and a normalized truncated Gaussian. With adjacent linear interpolation in variance and worst-case error limits of 1, 2 and 4 codes out of 255, the minima are 9, 7 and 5 unmodified levels, or 7, 5 and 4 jointly fitted levels. Integer certificates cover both exact and nearest 8-bit blend weights. Smaller banks reduce storage and filter time on two GPUs, with limited benefit once full-resolution drawing is included.

For motion, we bound the change in brightness at a point tracked through a translated image. On the five-level phase-balanced bank, the worst horizontal change falls from 31.18 codes for nonoverlapping boxes to 9.63 for fitted overlap and 9.69 for a triangular alternative. Three devices reproduce the main reduction on an adversarial input. The two overlapping filters give the same measurements on these probes. At equal level count, a Flutter control sharing the reduction and reconstruction is competitive in the live scene.

A separate finite search minimizes the worst tile error under a mixed-difference constraint across all XOR shifts of a column permutation. Compared with the spectral sampler, the resulting sparse layout reduced measured brightness changes by 37–42% on a moving checker test across three devices. An adversarial texture still caused severe flicker. Restricting preparation to the support of a glass strip saved about 60% of the dense path’s GPU time on M3. The live Flutter gains were smaller and inconsistent.

For known integer scrolling we derive the minimum number of current pixel queries needed to transport exact block sums given only the previous sums. On one M3, sharing the entering strips lowered full 4K GPU time against fresh bilinear reduction in 48 of 48 comparisons and against an optimized two-image update in 41. A separate local-area test bounds reuse under scattered edits. In live Flutter the matched engine control reached similar frame rates. The native scrolling results require reliable translation metadata.

We extend exact transport to a partial pixel correspondence and derive a shared midpoint estimate from the possible brightness of a crossing strip. On two 4K trajectories it reduced full-output M3 GPU time by a median 34.6% relative to fresh dense reduction. Exact line sums with twice the history and simple interpolation reached similar speeds. On three devices running the same Flutter narrow-strip probe, the midpoint reduced peak error from four to two codes versus linear interpolation. Linear usually performed better on a gradient. Neither Android device showed a convincing live frame-rate gain.

For a spatial reveal between two fixed layers, five retained values per scalar channel and cell suffice to obtain the exact blended mean in real arithmetic. We prove a 7.5-code worst-case lower bound for any four-coordinate continuous cell summary, even after convex filtering. In a 100-droplet live Flutter transition, direct display with this projection reached 79.4 versus 33.0 app frames/s on a Galaxy A05s and 89.0 versus 66.9 on a Galaxy A14 5G against the matched Flutter grid. Both Pixels were near their refresh limits. Cheaper summaries also gained speed from avoiding the full-size intermediate, with larger errors on aligned stripes. [Mobile evidence](#723-what-limits-a-live-mobile-frame) · [Proof](#724-how-many-values-must-a-moving-blend-retain) · [Native Android](#726-native-android-transition-timing)

For independently changing feed items we derive the minimum continuous summary for exact row cropping under a specific access model. On a Galaxy A05s, the cached full-resolution feed with occasional edits reached 67.3 app frames/s versus 42.4 with fresh dense reduction. A cheaper regular grid reached 69.3 with larger peak errors. A separate Android hardware-decoder experiment shows that distributing the same reads across more fragments can remove much of the cost of dense sampling. Both approaches depend on the source and device.

On physical iPhones, directly reducing the two decoder planes saved 48–49% of full-scene GPU time on a 16 Pro and 31% on a third-generation SE against a full-size RGB copy. A simpler paired control that also avoids the copy achieved similar times. With direct input, a separate [spatial clip test](#734-how-much-time-goes-into-drawing-the-glass) reduced full-scene GPU time another 13.5–21.6% against the original compute draw on those phones. The live feed stayed near the refresh ceiling with both cached rows and Flutter grid filtering. [Video](#732-decoded-video-on-physical-iphones) · [Scrolling](#733-live-scrolling-on-physical-iphones)

When every feed card changes every frame, rendering once into a shared full-size image increased Flutter app cadence from 17.7–18.0 to 34.2–34.6 frames/s on the A05s and from 44.2 to 59.9 on the A14 with bounded glass drawing. Calibrated Flutter filters shared most of this gain. On single-image inputs, iPhone frame spans sometimes improved without a change in cadence. We report those workloads separately (§§7.35–7.37).

The [Flutter video plugin](#738-hardware-video-inside-flutter) filters hardware decoder surfaces directly on six phone models. Against an intermediate full-size RGB copy, median panel updates saved 0.43–0.48 ms on iPhone 16 Pro, 0.79–0.86 ms on iPhone SE 3 and 1.40–1.78 ms on Galaxy A14. On Pixel 7 the same update cost 0.24–0.40 ms more despite a faster native render. Flutter frame spans did not consistently improve (§7.39).

A [playback study](#740-why-a-faster-render-can-have-a-slower-reply) locates the Pixel 7 reversal in codec handling and command submission. Preparing one video frame early cut the median request through Flutter’s `video_player` to 1.77–1.86 ms on Pixel 7, while median Flutter frame span increased slightly. On Galaxy A14 the 95th percentile of Flutter frame span fell from 8.25–8.43 to 4.65–4.69 ms in the same panel workload. This is a scheduling result with one frame of lookahead.

## 1. Problem and acceptance criteria

A compositor may reuse a field to draw several surfaces. Producing the field and producing the full image are different tasks. We measure each separately. A third experiment times Flutter frames that include moving content, capture, clipping and panel painting.

For the native SDR tests we use a **working engineering budget** of at least 40 dB whole-frame RGB PSNR and at most 8/255 maximum channel error on each of the four synthetic frames and two resized photos. At 40 dB, normalized root mean squared error is 0.01, or 2.55 code values. We also require the interior of a translated comb of one-pixel lines to stay within 2/255 of its expected mean at every tested offset. These are explicit acceptance choices made during development. They have no psychophysical calibration, and the six images are development examples. The package exposes both dense and sparse routes because spatial averages alone can hide objectionable failures.

The reference sets a target width. A blur can be useful when it matches the requested scale sufficiently closely and stays visually stable on the application's content. A consumer that requires faithful reproduction of arbitrary fine patterns should test the dense route or a full-resolution engine filter.

## 2. Existing filters and comparison points

Downsampling, a smaller blur and reconstruction are established techniques. [Pranckevičius, Fast blur with animated radius](https://aras-p.info/blog/2026/10/01/Fast-blur-with-animated-radius/) discusses a particularly close variance-based multiscale design. We use the cubic B-spline reconstruction trick described by [Sigg and Hadwiger](https://developer.nvidia.com/gpugems/gpugems2/part-iii-high-quality-rendering/chapter-20-fast-third-order-texture-filtering). [AMD FidelityFX Blur](https://gpuopen.com/manuals/fidelityfx_sdk/techniques/blur/) describes fused shared-memory filtering. The local box-chain baseline below is our implementation, with its own scale and quantization choices.

The row and column construction is in the family of [orthogonal Latin hypercube designs](https://doi.org/10.1080/01621459.1998.10473803). Sample organization across neighboring pixels has several precedents, including [NILE](https://research.nvidia.com/labs/rtr/publication/ahmed2026nile/). Equating filter gains between phases has precedents in [checkerboard suppression](https://arxiv.org/abs/2002.02117). Designed [spatiotemporal blue-noise masks](https://research.nvidia.com/publication/2022-07_spatiotemporal-blue-noise-masks) have spectral criteria. The older rotated crosses here use interleaved gradient noise (IGN). The use of IGN alone does not establish a blue-noise spectrum.

Our question is narrower. Can we guarantee certain tile moments, preserve thin axis-aligned lines in a single frame, and use the existing residual filter support to remove the phase modulation of a repeated tile? We compare to simpler constructions with the same number of texture instructions. The current study cannot rule out an earlier equivalent construction.

## 3. Complementary reduction

Index a tile by integer coordinates $g_x,g_y$. Partition its 32×32 source pixels into 16×16 disjoint 2×2 blocks. The following pseudocode uses four-bit integers. The function `reverse4` reverses the order of the four bits.

```text
s = 4 * (gx mod 4) + (gy mod 4)
sum = 0
for i = 0 .. 15:
    j = reverse4(i) XOR (15 if popcount(i) is odd else 0) XOR s
    sum += mean2x2(origin + (2*j, 2*i))
return sum / 16
```

With the first texel center at 0.5, the bilinear sample position is `origin + (2*j + 1, 2*i + 1)`. This uses 16 texture instructions on the native paths and accesses 64 distinct texels per complete tile. Flutter uses 64 explicit texel-center reads. Filtering, quantization, cache traffic and color conversion affect actual cost.

### 3.1 Per-tile guarantees

**Permutation.** Over the binary field let $R$ reverse the bits and $J$ be the 4×4 all-ones matrix. The linear part of the map is $F=(I+J)R$. Reversal commutes with $J$, $R^2=I$, and $J^2=0$ because four is even. Thus $F^2=I$. The affine shift by $s$ preserves the permutation.

**Marginals and cost.** Each block row and column occurs once. Each pixel row and column contributes two equally weighted samples. It follows immediately that the estimate equals the dense tile mean of any $f(x)+h(y)$, including a single row or column of light. A bilinear footprint touches at most two source rows. A deterministic, nonadaptive sampler confined to a tile that must distinguish black from a line on any one of 32 rows needs at least 16 such reads. This bound concerns a single tile without previously computed information. It says nothing about the optimal GPU implementation or the cost of a dense SIMD reduction.

**Polynomial moments.** Each output bit of $F$ is the parity of exactly three input bits. Fixing any two input bits leaves that output bit uniform. The inverse has the same property, including after a fixed shift. Within each selected block the two low pixel bits are independent and uniform. In a mixed monomial of total degree at most three, expanding the integer coordinates into bits gives terms with at most one bit from one axis and two from the other. The independence just proved gives these terms exactly the dense average. Pure powers follow from the marginals. [The integer check](benchmarks/validate.py) enumerates all ten monomials at every phase.

For a smooth signal on a tile, subtract any cubic Taylor polynomial. If the remainder is bounded by $ε$ pointwise then the two positive, normalized rules differ by at most $2ε$. This elementary bound can be useless at discontinuities. Cubic exactness is a property of reduction alone.

### 3.2 Complementarity and the residual

For fixed $i$, varying $s$ visits every $j$ once. The 16 phases partition the 256 blocks. On an input tiled with an arbitrary repeated 32×32 image the coarse values therefore form a 4×4 periodic array whose average equals the original tile mean. Any global integer translation of such an input is also in the class. Ordinary Gaussian filtering leaves a small periodic ripple.

Let $S$ denote the stride. The variance of a discrete box in source units is $(S^2-1)/12$. A centered cubic B-spline contributes $S^2/3$ in the reconstruction model. Our target coarse variance is

$$
v=\max\left(0,\frac{\sigma^2}{S^2}-\frac{5}{12}+\frac{1}{12S^2}\right).
$$

A sampled and truncated Gaussian has a different second moment from its untruncated continuous model. We correct that discrepancy while forcing every residue class modulo four to carry equal weight.

Start with normalized symmetric weights $w_i$ proportional to $\exp(-i^2/(2v))$, for $|i|\le\lceil3\sqrt v\rceil$. Let $r(i)=i\bmod 4$ with nonnegative residues. All sums include both signs.

$$
C_r=\sum_{r(i)=r}w_i,\qquad
q_i=\frac{w_i}{4 C_{r(i)}},\qquad
\mu_r=4\sum_{r(i)=r}q_i i^2,\qquad d_i=i^2-\mu_{r(i)}.
$$

$$
b=\frac{v-\sum_i q_i i^2}{\sum_i q_i d_i^2},\qquad
h_i=q_i(1+b d_i).
$$

Each class satisfies $\sum q_i d_i=0$, so its mass remains 1/4. Also $\sum_i q_i d_i i^2=\sum_i q_i d_i^2$, giving exactly the required second moment. Symmetry is retained. Among corrections to $q$ with these constraints, this one minimizes $\sum_i(h_i-q_i)^2/q_i$. To see this, write the correction as $q_i z_i$. Feasibility fixes the weighted inner product of $z$ with $d$ and makes it orthogonal to all class indicators. Cauchy–Schwarz gives equality when $z=b d$.

The implementation checks nonnegativity and applies this adjustment only for the complementary S=32 path when $1.6\le\sqrt v\le2.05$. The ordinary residual is used outside that range. For σ=64 the radius is six coarse cells. Adjacent weights can still be paired into linear samples. There is no extra filter support. [Dart tests](test/quality_test.dart) check 451 residual widths at 0.001 spacing.

**Consequence.** Convolution with $h$ in each dimension gives every pair of residue classes weight 1/16. On a 4×4 periodic coarse image the result at every cell is its mean. Equivalently the one-dimensional response has zeros at π/2, π and 3π/2. The partition of unity of the cubic spline preserves this constant. The proof assumes periodic extension or an interior footprint, ideal arithmetic, and no temporal accumulation or grading. The finite-precision pipelines are tested separately. The desired constant is the box mean. Even a true finite Gaussian can retain a small nonzero periodic component.

### 3.3 Borders and impulse response

Rounding coarse dimensions upward avoids dropping a partial tile. Physical coordinates use `(pixel + 0.5) / S - 0.5` before cubic interpolation. Repeating the first *averaged* tile at a boundary can move bright objects as much as a tile into the extension. In the guarded variant we compute two additional coarse cells on each side by clamping **source** coordinates before reduction. Outside a vertical edge the extension varies only in the other direction, so the exact marginal property makes further columns redundant. The same holds for rows and constant corners. Two extra cells support the cubic reconstruction. A 4K field grows from 120×68 to 124×72, or from 31.9 to 34.9 KiB per RGBA8 texture before allocation overhead.

The operator is periodically shift varying. In an infinite interior, an isolated impulse is missed at 960 of 1024 source positions within a given tile and has 16 times its correct total mass at the other 64. A selected impulse produces a kernel centered on the tile, with a per-axis center error of up to 15.5 pixels. Summing the reconstructed basis on pixel centers gives conditional σ=63.3305. Including uniformly distributed within-tile offsets gives RMS width 64.0000. This calculation explains what the variance model measures and why an isolated point light is unsafe for sparse reduction.

## 4. Implementations

* [Metal](benchmarks/metal/shaders.metal) uses one thread per sparse tile, half-precision accumulation, an RGBA8 field, a fused separable residual and four bilinear lookups per reconstructed pixel. The dense S=32 comparator uses a 32-lane SIMD reduction. The [host](benchmarks/metal/verify_final.mm) pairs coefficients and interleaves methods.
* [CUDA](benchmarks/cuda/coverage_bench.cu) tests the complementary sampler with the ordinary residual and unguarded borders. It uses texture objects, float accumulation and RGBA8 results. The earlier L4 run predates the matched weights and guard. The follow-up in Section 7.7 adds spectral sampling and fitted reconstruction with the earlier residual.
* [Flutter](lib/src/hyperblur_pipeline.dart) implements the sampler and matched weights in the explicit image pipeline for balanced and temporal S=32. Set `preserveEdges: true` for the guard. The scope enables it with `sampleFullImage: true`. The default scope captures a smaller raster directly. Flutter uses two separate residual draws and a 16-read cubic reconstruction. The scope captures a selected background after paint. A later frame consumes it, so a moving backdrop can lag. No native Metal or CUDA benchmark kernel is invoked by the Dart package.

## 5. Results

### 5.1 Full-frame native Metal

Apple M3, macOS 26.3, Metal compiler mode 3.2. Four pre-generated RGBA8 synthetic scenes differ by translations of (9,5) pixels per step. Each timed method rotates through the four sources. We shuffled the methods and output types within each iteration, discarded 12 warmups, and collected 60 command-buffer GPU intervals per method per run. We repeated the process three times. The table reports the median of the run medians and the median of the run p95s. The field column stops before reconstruction. Full output includes the destination write. Upload, reference, readback and display are outside the timers.

Quality compares all RGB pixels against a separable, normalized, ±192-pixel discrete Gaussian using FP32 arithmetic on the **same** RGBA8 source with clamp extension. PSNR uses unit peak and a mean over all three channels. The synthetic column averages the four individual dB scores. Tokyo and Alpine are two 1376×768 JPEGs resampled to 3840×2160 in sRGB for quality testing. They provide limited evidence about native 4K detail. Peak is the largest absolute channel error across all six images, in 8-bit levels. Guarded rows share the border extension and phase-balanced residual. The dense method uses every source pixel. The regular grid uses sixteen uniformly spaced bilinear samples.

| Method | Field ms | Full ms | Full p95 ms | Synthetic dB | Tokyo dB | Alpine dB | Peak |
|---|---:|---:|---:|---:|---:|---:|---:|
| Guarded complementary | 0.150 | 0.966 | 1.682 | 54.85 | 50.14 | 52.31 | 3.99 |
| Guarded IGN phase | 0.151 | 0.969 | 1.673 | 54.64 | 49.80 | 51.74 | 4.56 |
| Guarded bit reversal | 0.154 | 0.983 | 2.414 | 54.45 | 52.08 | 53.70 | 3.78 |
| Guarded regular grid | 0.482 | 1.381 | 2.062 | 28.16 | 47.49 | 54.12 | 114.50 |
| Guarded four taps | 0.084 | 0.899 | 1.635 | 36.80 | 42.44 | 45.70 | 26.53 |
| Guarded eight taps | 0.120 | 1.108 | 2.333 | 37.88 | 41.38 | 47.08 | 16.67 |
| Guarded dense | 0.437 | 1.266 | 2.127 | 56.30 | 53.77 | 56.21 | 3.23 |
| Box chain S=32 | 0.710 | 1.722 | 2.493 | 52.27 | 43.71 | 47.15 | 63.85 |
| Box chain S=16 | 0.757 | 1.707 | 2.924 | 52.78 | 47.73 | 48.46 | 39.15 |
| Apple MPS | — | 1.534 | 2.713 | 56.84 | 56.28 | 55.66 | 1.54 |

The full pass used about 24% less median GPU time than guarded dense and 37% less than MPS. Run medians ranged from 0.933 to 1.030 ms for HyperBlur, 1.220 to 1.904 ms for guarded dense and 1.456 to 1.589 ms for MPS. The small differences among the three irregular 16-tap methods fall within run variability. The native blit took 0.803 ms and compute copy took 0.806 ms. Neither is a universal memory bandwidth limit. [Runs one](benchmarks/results/comparisons/m3-1.txt), [two](benchmarks/results/comparisons/m3-2.txt), [three](benchmarks/results/comparisons/m3-3.txt) and [photo data](benchmarks/results/comparisons/photos.txt).

### 5.2 What changed the error?

| Complementary sampler | Full ms | Synthetic dB | Tokyo dB | Alpine dB | Repeated mask, red range |
|---|---:|---:|---:|---:|---:|
| Ordinary residual | 0.965 | 53.93 | 43.66 | 48.02 | 63–65 |
| Equal phase mass and variance | 0.962 | 53.87 | 43.61 | 47.96 | 64–64 |
| Also clamp at source edges | 0.966 | 54.85 | 50.14 | 52.31 | 64–64 |

The residual constraint removes a small periodic ripple and slightly reduces PSNR on these photos. **The edge treatment accounts for the large photographic improvement.** Giving bit reversal the same border policy also improves its quality. A selective comparison against unguarded alternatives would disguise this result.

### 5.3 Translation, aliasing and a counterexample

The [Metal sweep](benchmarks/results/comparisons/metal_stripes.csv) uses a 1024² source and measures every reconstructed red pixel in the central 512². For all 32 offsets of a period-32 white line on black, the complementary method returned 8 for vertical, horizontal and $x+y$ diagonal lines. The guarded four-tap method ranged from 0 to 26 on axis-aligned lines and 4 to 35 on the diagonal. The repeated mask uses white blocks where `j XOR F(i) < 4`. It occupies one quarter of each tile.

**Failure case.** Choose white blocks exactly where `j XOR F(i) == s(gx,gy)`. This image repeats every 128 pixels, with only 1/16 white. Every selected footprint is white. The guarded complementary result was 255 everywhere in the test interior, while dense and MPS returned 16. No normalized residual can infer the missing black samples. The source-level sampling rule is deterministic. It is not an unbiased estimator for every input.

[Frequency analysis](benchmarks/frequency.py) evaluates unit-amplitude complex plane waves on an infinite lattice. It computes the 4×4 discrete Fourier transform of the sixteen local gains and weights each sideband by the separable residual response. The error is coarse RMS versus dense reduction with the same residual, before quantization and reconstruction. The following values are maxima over 36 directions at 5° spacing. No bound is implied between angles.

| Cycles per 32 pixels | Complementary | Bit reversal | Regular grid |
|---:|---:|---:|---:|
| 0.08 | 0.00000028 | 0.000051 | 0.000388 |
| 0.25 | 0.000201 | 0.002418 | 0.000055 |
| 1 | 0.061964 | 0.004966 | 0.000227 |
| 4 | 0.123559 | 0.139712 | 0.923880 |
| 8 | 0.068916 | 0.278009 | 0.707107 |

The low-frequency result agrees with cubic moment preservation. A diagonal wave with one cycle per tile along its direction generally lacks a 32-pixel period along each coordinate. Its error can be substantial. [Full sweep](benchmarks/results/comparisons/frequencies.csv).

### 5.4 CUDA replication of the sampler

One NVIDIA L4 run on Google Cloud, driver 580.196.07, CUDA 12.4. Same size, σ and sample counts, with CUDA events, four CUDA-generated inputs and a full-resolution paired separable RGBA8 reference. This reference and scene differ from Metal. Compare methods within the table. Vertical comb results here are means of the filtered coarse field, measured separately from full output.

| Method | Field ms | Full ms | Full p95 ms | Mean dB | Vertical mean range |
|---|---:|---:|---:|---:|---:|
| Complementary | 0.033 | 0.315 | 0.325 | 53.52 | 8–8 |
| IGN phase | 0.042 | 0.319 | 0.332 | 53.98 | 8–8 |
| Bit reversal | 0.036 | 0.314 | 0.325 | 53.58 | 8–8 |
| Regular grid | 0.092 | 0.371 | 0.382 | 37.81 | 0–32 |
| Four taps | 0.020 | 0.303 | 0.310 | 41.76 | 0–25.22 |
| Eight taps | 0.031 | 0.311 | 0.321 | 43.22 | 0–20.09 |
| Dense | 0.178 | 0.455 | 0.475 | 55.34 | 8–8 |
| Box chain | 0.187 | 0.465 | 0.480 | 50.29 | 8–8 |

The full-pass penalty over four taps was about 0.012 ms. The simpler phase controls were competitive. This is a second backend tested by the project, with no independent laboratory replication. [L4 samples](benchmarks/results/comparisons/l4.txt).

### 5.5 Flutter panels

A separate [Flutter profile application](example/lib/benchmark.dart) ran on the M3 with Flutter 3.47.5 at 1600×1200 physical pixels, DPR 2 and σ=32 logical pixels. The scene animates 100 colored circles and 16 lines. Panels occupy 64% of the viewport in aggregate. Each case has 30 warmup frames and 90 measured frames in one shuffled session. The table shows **median Flutter raster duration in milliseconds**, including the scene. No scanout, power or GPU-only inference follows from these numbers.

| Implementation | 1 panel | 4 | 16 | 32 | 16 overlapping |
|---|---:|---:|---:|---:|---:|
| Separate BackdropFilters | 1.522 | 2.197 | 10.034 | 11.601 | 7.088 |
| Grouped BackdropFilters | 1.556 | 0.279 | 1.506 | 1.644 | — |
| One clipped ImageFiltered redraw | 0.309 | 1.737 | 0.796 | 1.857 | 1.756 |
| Balanced scope, individual cards | 1.455 | 1.748 | 5.001 | 9.981 | 2.045 |
| Balanced scope, one panel group | 1.494 | 1.447 | 1.528 | 1.529 | 0.290 |
| Full capture, complementary panel group | 1.473 | 1.456 | 1.501 | 1.499 | 0.626 |

At 32 panels the full-capture group had raster p95 1.733 ms and UI p95 0.568 ms. Grouped filters had 2.155 and 0.722 ms. The panel group clips a single draw to a union of rectangles. The large improvement relative to individual cards is chiefly a batching result. For a single panel, a clipped shared redraw won this run. The anomalously fast four-panel grouped case and the variation with order warrant repeated sessions under controlled power and load before ranking similar methods.

A scope samples a named background from a prior paint. Backdrop filters operate on preceding content. Overlapping independent filters may repeatedly blur the same region, while a union paints once. We omit the grouped filter for overlap following [Flutter's grouping guidance](https://api.flutter.dev/flutter/widgets/BackdropFilter-class.html). The overlap layout also covers less unique area. These are implementation comparisons with different latency and semantics. [All 44 cases and raw frame durations](benchmarks/results/comparisons/flutter_m3.jsonl).

### 5.6 Motion check

A [Flutter regression test](test/quality_test.dart) translates a 1024×128 red ramp by ±16 physical pixels, half a coarse cell. The temporal path uses current-frame weight 0.22. At 16 interior samples in each direction, bilinear history reprojection with the supplied shift stayed within one 8-bit level of the current frame filtered without history. With zero shift all 16 discrepancies exceeded one level. A cut to uniform green then rejected the previous red component. The test checks the sign, fractional interpolation and neighborhood clamp on this scene. It provides no general bound on motion trails.

## 6. Searching the sampling layouts

### 6.1 A filtered spectral objective

The controls suggest that cubic exactness alone predicts neither aliasing nor perceived smoothness. We kept the same sample count, residual and border rules and searched the coupling of row locations with the phase address. [Heitz et al.](https://eheitzresearch.wordpress.com/762-2/) already organize neighboring low-discrepancy samples to shape screen-space error. Here the objective is specific to a deterministic box reduction followed by a known low-pass filter. We use no image training set. The development scenes were already known.

Number the 16 rows and columns of 2×2 footprints from zero. Work over four-bit vectors with XOR addition. Let $g=4(x\bmod 4)+(y\bmod 4)$ index the coarse tile phase. Select column $j=Fi\oplus Ag\oplus s$ for row $i$. We evaluate all 24 matrices $F=J+P$, with all-ones matrix $J$ and permutation matrix $P$, and all 20,160 invertible binary matrices $A$. Each output bit of $F$ depends on three input bits, as does each bit of its inverse. Section 3's cubic and partition arguments still apply. The seed $s$ is fixed to zero in the implementation.

For a complex sinusoid with horizontal frequency $u$ in cycles per tile, the squared magnitude of its normalized Walsh coefficient on the sixteen pair averages is

$$
E_k(u)=\cos^2(\pi u/32)\prod_{b\in\{1,2,4,8\}}
\begin{cases}
\sin^2(\pi ub/16) & k\,\&\, b\ne 0,\\
\cos^2(\pi ub/16) & \text{otherwise}.
\end{cases}
$$

The first factor averages two pixels. The product follows by summing over independent column bits. On substituting $j$, character $k$ in the column becomes character $F^T k$ in the row, $A^T k$ across tile phases and a seed-dependent sign. The zero character gives the dense mean. Averaging squared error over the 16 seeds removes cross terms. This averaging is a design choice. It is distinct from the quality of any one seed.

Write $H(u)$ for the Fourier response of the matched residual. For masks 0, 1, 2 and 3 on an axis of the phase grid, let $G$ be, respectively, $|H(u)|^2$, $|H(u+1/2)|^2$, and for either remaining mask the mean of $|H(u\pm1/4)|^2$. These are the powers of the four two-bit Walsh carriers after filtering, averaged over the output phases. For $c=A^T k$, let $c_x$ and $c_y$ denote its high and low two bits. The score sums

$$
\sum_{k=1}^{15} E_k(u) E_{F^Tk}(v) G_{c_x}(u)G_{c_y}(v)
$$

over a 256×256 midpoint grid on $[0,16]^2$ with area weights divided by $u^2+v^2+0.05^2$. This heuristic favors low frequencies. The objective compares filtered coarse samples with dense reduction before reconstruction. Precomputing one tensor indexed by $k,F^Tk,A^Tk$ makes exhaustive enumeration inexpensive. The [search and independent DFT check](benchmarks/phase_search.py) use only Python's standard library.

### 6.2 Decorrelating a specific failure class

We require $A+I$ to be invertible, leaving 5,824 phase maps. Consider a 128-periodic texture specified on 2×2 footprints by an arbitrary function of $j\oplus F_0i\oplus g$ for any original row map $F_0$. At fixed $i$, our readings traverse all 16 arguments once as $g$ varies, because the varying term is $(A+I)g$. The phase-balanced residual therefore returns the correct interior mean in exact arithmetic. This covers the aligned original and reversal masks. Translation that carries a coordinate across a tile boundary need not preserve this form.

In order of input bit values 1, 2, 4, 8, the chosen columns are $F=(11,14,7,13)$ and $A=(11,7,9,1)$. Its modeled energy is 0.002645, down 23.9% from 0.003475 for the original layout and equal to the unconstrained phase optimum within rounding. Simple bit reversal scores better at 0.002363. At zero translation the new layout returns 16 on the two older masks, as does dense reduction. Its **own** aligned mask still returns 255 instead of 16. Any fixed sparse pattern admits a corresponding input that only lights its footprints.

## 7. Preserving local brightness at lower reconstruction cost

### 7.1 Corrected knots

The CPU experiment suggested a second, independent improvement. Direct evaluation of a cubic over every output pixel is expensive. Store two samples per coarse cell along each axis, including both endpoints of the domain. Evaluate one linear interpolant between successive samples. Classical [endpoint corrections for trapezoidal quadrature](https://dlmf.nist.gov/3.5) and [hardware-assisted cubic filtering](https://developer.nvidia.com/gpugems/gpugems2/part-iii-high-quality-rendering/chapter-20-fast-third-order-texture-filtering) are relevant precedents. The two implementations below use a discrete pixel-center correction with positive cubic weights and a fixed error budget.

For a cubic segment $s$ in coarse coordinates, store $s(t)-cs''(t)$ at each endpoint of a half-cell. For $n=16$ physical pixels per segment and $S=32$, use $c=(2n^2+1)/(24S^2)$. On a segment of length $d=n/S$ the chord error at fraction $u$ is

$$
\frac{d^2u(1-u)}6\left[(2-u)s''(t)+(1+u)s''(t+d)\right].
$$

Average at $u=(j+1/2)/n$ for $0\le j<n$. By symmetry each derivative has coefficient $c/2$. The linear interpolation of the endpoint corrections has exactly this same mean. Since the standard cubic B-spline is twice continuously differentiable, successive segments share their corrected knot. Applying the construction separably preserves the direct cubic **mean on each complete aligned 16×16 block** in real arithmetic. The CPU variant uses only horizontal segments and evaluates the vertical cubic directly. The GPU variant corrects both axes and stores a $(2W+1)\times(2H+1)$ intermediate for a guarded $W\times H$ field. Ordinary bilinear interpolation reads the final color.

The [coefficient check](benchmarks/knots.py) verifies nonnegativity and mean equality with rational arithmetic. To bound error, convolve the reference and fitted basis weights with Section 3's matched residual and form their respective outer products at all 32² output phases. Each difference vector has zero sum. For coarse inputs between 0 and 255, the maximum absolute deviation is 255 times the sum of its positive entries. Clamping source indices only merges coefficients. Numerical evaluation gives **0.885 levels** for fitted knots versus **1.509** for uncorrected knots. This bound compares reconstructions of the same input before quantization, at σ=64, stride 32, without temporal history, color transforms, partial pixels or inexact filtering. It does not bound differences from Gaussian convolution. The [CPU analysis](benchmarks/cpu/README.md) separately accounts for fixed-point endpoints.

### 7.2 Native Metal results

A new [interleaved experiment](benchmarks/metal/phase_study.mm) measured 3840×2160 RGBA8 at σ=64. Each of three runs shuffles methods for 12 warmups and 60 timed iterations. We report the median of run medians and median of nearest-rank p95s. The timing includes any intermediate image generation and full output writes. The intermediate reconstruction caches use RGBA16F. The quality columns use the same four synthetic frames and two scaled photographs as Section 5. Peak is the worst absolute channel error against the FP32 reference across all six images, in 8-bit levels.

| Reduction and reconstruction | ms | p95 ms | Synthetic dB | Tokyo dB | Alpine dB | Peak |
|---|---:|---:|---:|---:|---:|---:|
| Original, cubic | 0.553 | 0.953 | 54.85 | 50.14 | 52.31 | 3.99 |
| Reversal, cubic | 0.560 | 0.972 | 54.45 | 52.08 | 53.70 | 3.78 |
| Spectral, cubic | 0.562 | 0.977 | 55.73 | 51.75 | 53.04 | 3.70 |
| Spectral, linear only | 0.500 | 0.551 | 55.06 | 51.07 | 52.54 | 5.22 |
| Spectral, 4× centered cache | 0.536 | 0.595 | 55.70 | 51.63 | 52.97 | 3.68 |
| Spectral, plain half-cell | 0.503 | 0.583 | 55.54 | 51.19 | 52.67 | 3.78 |
| Spectral, fitted half-cell | 0.510 | 0.643 | 55.72 | 51.75 | 53.04 | 3.60 |
| Reversal, fitted half-cell | 0.503 | 0.644 | 54.44 | 52.07 | 53.69 | 3.77 |
| Dense, fitted half-cell | 0.761 | 0.913 | 56.28 | 53.76 | 56.21 | 3.27 |
| Apple MPS | 1.116 | 1.494 | 56.84 | 56.28 | 55.66 | 1.54 |

Versus spectral cubic, the mean of per-frame RGB RMS deviations fell from 0.218 levels for plain knots to 0.167 for fitted knots. The maximum deviation after output quantization was one level for both. Simple direct linear drawing reached five levels, yet also passed the original Gaussian tolerance. The fitted method trades a small additional pass for accuracy. The faster full output versus MPS is shared by several controls. Absolute timing varied substantially between sessions, including a change in the original path from 0.966 to 0.553 ms. Only compare methods within the same interleaved experiment.

### 7.3 Motion and smoothness

We translated each 1024² input by one pixel per axis per frame for 32 frames. Motion error compares each output with the corresponding pixel one step to the right and below in the preceding frame. Results are RMS over RGB in the central 416² region over 31 transitions, in 8-bit levels. A constant field would score zero, so inspect spatial accuracy alongside this metric. The [raw sweep](benchmarks/results/phase/motion.csv) includes extrema and RMS spatial second differences.

| Method | Moving UI | Tokyo | Alpine |
|---|---:|---:|---:|
| Original cubic | 0.592 | 0.833 | 0.711 |
| Reversal cubic | 0.679 | 0.887 | 0.728 |
| Spectral cubic | 0.522 | 0.843 | 0.724 |
| Spectral fitted | 0.522 | 0.843 | 0.724 |
| Eight-footprint parity subset, cubic | 0.631 | 1.118 | 0.907 |
| Dense fitted | 0.407 | 0.405 | 0.406 |
| MPS | 0.154 | 0.150 | 0.166 |

The spectral layout reduced UI fluctuations and improved still-image PSNR over the original in five of six development images. On the first synthetic frame PSNR fell from 55.07 to 54.83 dB. The original was slightly steadier on the moving photographs. Reversal retained the stronger photographic PSNR. The experimental eight-footprint rule saved field generation time (0.088 versus 0.140 ms) at the expense of increased photo fluctuations. We excluded it from the package. Both axis-aligned combs returned red level 8 throughout the crop at all offsets for the fitted spectral path. Diagonal translations of the constructed masks can still pulse visibly. The diagonal period-32 comb in this sweep visits only even phases.

### 7.4 CPU and Flutter

On a single M3 CPU thread, using the original sampler, the corrected horizontal ramp took **2.130 ms at 4K** versus 6.477 ms for direct cubic, 2.169 ms for plain ramps and 2.601 ms for dense reduction with fitted ramps. At 1080p the corrected path took 0.441 ms versus 1.572 ms for direct cubic. These include the complete output image. The 4K mean per-frame RMS discrepancy from direct cubic declined from 0.218 to 0.191 levels with correction. All eight tested outputs stayed within one level of direct cubic at every RGB pixel. The Gaussian comparison used a sampled grid. The [NEON implementation, Accelerate control, measurements and limitations](benchmarks/cpu/README.md) are separate from the Flutter runtime.

In a [36-case Flutter profile session](benchmarks/results/phase/flutter_m3.jsonl), 1600×1200 at DPR 2, full-capture batched spectral rendering had median raster times of 0.973 and 0.671 ms with direct cubic for 1 and 16 regions. Fitted reconstruction measured 0.849 and 0.549 ms respectively. Each number is the median of three shuffled blocks of 90 frames after 30 warmups. The one-region original layout went from 0.469 to 0.537 ms with fitting. The package can draw an ungraded, axis-aligned cached region directly with a filtered image. Extra render passes can outweigh that saving. Run-to-run variation is large. The sampler and reconstruction options therefore remain opt-in.

### 7.5 Native particle demo with full-resolution inputs

In the [native macOS profile app](benchmarks/live/README.md) 17, 40 or 64 moving droplets stretch, merge and split. The boundary is extracted from a smooth union of implicit shapes using marching squares. One path clips the blur and guides the moving highlights. The background is a procedural neon skyline, a wave of light or an alpine sunset. Each scene is evaluated at every physical pixel. Each frame produces a single RGBA image which supplies both the visible background and the input to the blur. We check its dimensions against the app's physical surface and use no prior-frame capture or scaled photograph.

Full input uses `HyperBlurPipeline.processImage` with spectral sampling, guarded borders, display-space RGB and cubic drawing through `HyperBlurImage.fromField`. The fitted method changes only reconstruction. Both read the **current full-size image**, then reduce it internally as part of approximating σ=64. Shared Flutter uses one BackdropFilter clipped to the same moving surface. The separate control places one filter in each particle's area of influence inside the surface. It can blur overlap regions repeatedly. Comparing against the shared control better isolates the cost of the blur.

Each cell is the median of three shuffled run medians in ms. Each run discards 20 warmup frames and records 80. The four method columns measure Flutter raster duration with the whole scene. The last column measures UI duration for the full-input cubic method, including generating the changing geometry. These stages can overlap. The 4K backing surface extends beyond the Mac's 2880×1864 display.

| App surface | Particles | Full input | Fitted | Shared Flutter | Separate Flutter | Full input UI |
|---|---:|---:|---:|---:|---:|---:|
| 1080p | 17 | 0.740 | 1.962 | 0.872 | 9.110 | 3.550 |
| 1080p | 40 | 0.785 | 1.905 | 0.934 | 16.623 | 4.374 |
| 1080p | 64 | 0.809 | 1.859 | 0.916 | 25.409 | 4.024 |
| 4K | 17 | 0.717 | 4.830 | 1.387 | 8.806 | 3.303 |
| 4K | 40 | 0.838 | 4.976 | 1.536 | 22.377 | 4.564 |
| 4K | 64 | 0.697 | 4.433 | 1.331 | 38.387 | 4.071 |

At 4K the full-input cubic method used **45–48% less median Flutter raster time** than one shared engine filter across the three scenes. With 64 particles, the three run medians were 0.697, 0.675 and 0.737 ms versus 1.326, 1.331 and 1.399 ms. Both achieved approximately 60 Flutter frames/s. Separate filters achieved 25.3. At 1080p the corresponding reduction in raster time over the shared control ranged from 12 to 16%. There is no comparable improvement in UI time. At 4K with 40 particles the UI stage took 4.564 ms with full-input cubic and 4.099 ms with the shared filter. Fitted reconstruction was slower than direct cubic in every one of these Flutter workloads, despite the favorable native Metal microbenchmark. The software stacks and intermediate image costs differ.

These results supersede the initial particle trials with reduced captures. We also changed the source artwork and frame delivery, so comparing those sessions cannot isolate the cost of input resolution. The full-resolution test equalizes source dimensions and avoids a previous-frame capture. Sparse reduction can still lose fine features. The performance comparison does not establish equivalent blur appearance or a GPU speedup of the same size as the raster-stage difference.

Frame cadence is estimated from 79 intervals between the first and last Flutter vsync timestamps of each block. These figures describe app behavior. They do not measure display presentation, isolated GPU time or input latency. The [raw measurements](benchmarks/results/live) include all frame timestamps, build durations and raster durations. The [gallery](https://rahiche.github.io/hyperblur/demos.html?clip=live-orbit-full) preserves frame holds caused by recording overhead on a 60 fps playback timeline. Those recordings were made in separate runs. The earlier reduced-capture scope experiment in Section 5 addresses a different workflow.

### 7.6 Replicating the CPU result on x86-64

Two short-lived Google Compute Engine instances used Intel Cascade Lake, two virtual CPUs and 8 GiB of RAM each. Each program used a single thread. The Linux and Windows binaries share an x86 SIMD implementation and the same four generated inputs. The two photographs from the M3 experiment are replaced by generated gradients, so compare methods **within** a system. The numbers below are medians of three shuffled run medians. Each run uses eight warmups and 40 observations per method and resolution.

| 4K CPU time, ms | Direct cubic | Plain ramp | Fitted ramp | Dense with fitted ramp |
|---|---:|---:|---:|---:|
| Debian 12 | 21.630 | 6.832 | 6.849 | 12.959 |
| Windows Server 2022 | 22.930 | 7.359 | 7.306 | 14.579 |

Using 16-pixel ramps with the original sampler reduced 4K CPU time by a factor of 3.16 on Linux and 3.14 on Windows. The speed comes from sharing reconstruction work across a segment. The correction improves accuracy at similar cost to plain interpolation. On both systems, every measured RGB value from the fitted path stayed within one level of the same field drawn with direct cubic. This comparison isolates drawing error. It excludes the sparse reduction's failures. The [implementation, logs and error certificates](benchmarks/cpu) are separate from the Flutter package.

### 7.7 Full-output replication on NVIDIA

We added [the spectral layout and corrected knots to CUDA](benchmarks/cuda/knots_bench.cu). This experiment retains the earlier CUDA RGBA8 field, ordinary residual, unguarded border and four procedural frames. It does not test the matched residual or the guard. Fitted and plain paths build a float4 texture of 241×137 knots and read it with linear texture filtering. The direct path evaluates cubic with four bilinear samples per output pixel. All paths write 3840×2160 RGBA8. The single L4 session used CUDA events, 16 warmups, 100 measured frames per method and shuffled order. Columns report median and nearest-rank p95 GPU time, mean PSNR against the full CUDA reference, and RGB error in 8-bit levels relative to the **same sampler's direct cubic**.

| Sampler and drawing | Median ms | p95 ms | dB | Mean absolute error | Peak |
|---|---:|---:|---:|---:|---:|
| Spectral cubic | 0.330 | 0.339 | 53.57 | 0 | 0 |
| Spectral plain | 0.175 | 0.184 | 53.34 | 0.03468 | 2 |
| Spectral fitted | 0.177 | 0.187 | 53.55 | 0.01364 | 1 |
| Shifted reversal fitted | 0.178 | 0.188 | 53.92 | 0.01368 | 1 |
| Original fitted | 0.170 | 0.180 | 53.51 | 0.01368 | 1 |
| Dense fitted | 0.326 | 0.334 | 55.32 | 0.01357 | 1 |

The spectral fitted variant used 46.3% less GPU time than spectral cubic. Compared with plain interpolation it used 1.2% more median time and reduced mean absolute difference from cubic by 60.7%. With differences this small in absolute color levels, visibility remains an open question. Reversal scored higher against the reference at essentially the same speed. The original fitted path was the fastest in this session. See [all 1,200 event samples and 48 image comparisons](benchmarks/results/ports/l4.txt).

### 7.8 Exporting the same masked images

A renderer that draws an interactive frame quickly may still be slow when an application needs the resulting pixels in CPU memory. We exported three frozen frames from Section 7.5 at 2.5 seconds, each with its own full-size alpha mask. Each renderer received the same decoded source and mask dimensions. Work included one shared blur, masking, compositing over the original and returning a CPU-readable 8-bit image. The tests exclude decoding, animation, highlights, display and file encoding. The renderers can differ in intermediates, cache reuse, border extension, allocations, color conversion and synchronization.

**Similar strength needs calibration.** At parameter 64, the Mac Flutter image filter spread a black-to-white step over 116 pixels between 10% and 90% red. HyperBlur measured about 160, SwiftUI 154 and Core Image 164. The Pixel's RenderEffect measured 96–98. We kept HyperBlur at σ 64 and adjusted each control toward a 162-pixel transition using only a separate step image. Final widths sampled every two pixels ranged from 158 to 164. This is a check on blur strength. Surface texture, temporal stability and perceived smoothness can still differ. The live BackdropFilter timings in Section 7.5 use equal nominal settings without this calibration. The image filter calibration cannot be applied retroactively to the backdrop filter.

| Host and renderer | 1080p ms | 4K ms |
|---|---:|---:|
| Mac M3 · SwiftUI ImageRenderer | 3.981 | 10.793 |
| Mac M3 · Core Image | 6.987 | 16.020 |
| Mac M3 · Chrome Canvas 2D | 11.800 | 29.500 |
| Mac M3 · Flutter, session A | 2.708 | 8.549 |
| Mac M3 · HyperBlur cubic, A | 4.882 | 14.594 |
| Mac M3 · Flutter, session B | 3.648 | 9.662 |
| Mac M3 · HyperBlur fitted, B | 6.160 | 17.248 |
| Pixel 9 Pro · Android RenderEffect | 14.112 | 75.346 |
| Pixel 9 Pro · Flutter, session A | 12.449 | 54.119 |
| Pixel 9 Pro · HyperBlur cubic, A | 17.054 | 69.879 |
| Pixel 9 Pro · Flutter, session B | 10.608 | 72.898 |
| Pixel 9 Pro · HyperBlur fitted, B | 15.331 | 83.117 |

Each cell is a median of the three scene medians, using ten timed exports after two warmups per scene. Flutter and one package method alternate within each session. Both SwiftUI and Core Image use native Swift, Android uses Java, and Chrome uses a standalone canvas with getImageData. Mac Flutter runs in profile mode. Android runs release builds on physical Pixel 9 Pro devices with Android 15 in Firebase Test Lab. Sessions may use different units. The control time varied substantially between runs. Compare a package method to the Flutter row from its own session. Treat cross-API comparisons as descriptive.

**The built-in Flutter filter completed exports sooner in every paired scene** on both systems, at both sizes. The Mac raster advantage in Section 7.5 therefore does not justify a general speed claim for full-image export. Copies, shader work, layer creation and synchronization were timed together. The data cannot tell us which explains the difference. They do not establish a ranking for live native animation on phones.

An additional iOS 18.5 simulator run on the M3 took 5.572 and 13.882 ms in SwiftUI and 52.066 and 105.073 ms in Core Image at 1080p and 4K respectively. These are host-side simulator measurements. Signing failed for the original physical iPhone export builds. The later iPhone tests in §§7.32–7.33 cover decoded video and scrolling. The [protocol](benchmarks/ports), [input hashes and raw records](benchmarks/results/ports) include the calibration traces, scanlines and masked-scene probes.

### 7.9 Eight blur widths in one texture

The single-width experiment leaves an important question open. Can an application vary the amount of blur across glass objects without capturing or reducing a background once per strength? We extend the filtering rule to a range of widths, keep the source at the physical viewport resolution and draw rectangular pieces of a common texture through one moving outline. This is a gather operation. It does not model occlusion or optical defocus. [Kraus and Strengert](https://www.cs.cit.tum.de/fileadmin/w00cfj/cg/Research/Publications/2008/Quasi-Convolution_Pyramidal_Blurring/grapp08.pdf) and [Hammon](https://developer.nvidia.com/gpugems/gpugems3/part-iv-image-effects/chapter-28-practical-post-process-depth-field) describe earlier multiscale and spatially varying blurs. The maximum-entropy characterization of discrete Gaussians also has [prior work](https://arxiv.org/abs/1801.02373).

**A phase-balanced family.** Use S = 32 and a bilinear tent for reconstruction. The discrete box variance is (S²−1)/12. Averaging the tent on the half-pixel grid gives S²/6 + 1/12, by summing the weights (1−|x|/S)/S for half-integer |x| < S. Together they contribute S²/4. This is an interior, phase-averaged second moment of the underlying one-dimensional model. Fixed subpixel phases and sparse impulses need not have that variance.

For a desired σ in [48,104] physical pixels set v = σ²/S² − 1/4. For i from −11 through 11 choose

```text
Z_r(λ) = sum of exp(−λ j²) over j in [−11,11] with j ≡ r mod 4
w_i    = exp(−λ i²) / (4 Z_(i mod 4)(λ))
sum_i i² w_i = v .
```

Reflection pairs the classes 1 and 3, giving a symmetric probability kernel. Its second moment has derivative −¼ times the sum of the four conditional variances of i², strictly negative. The values at λ = 0 and 1 are 43.5 and approximately 1.50134, bracketing the entire target range [2,10.3125]. Bisection finds a unique solution. For any feasible distribution p, the expected log w under p equals that under w by the phase and variance constraints. Thus H(w)−H(p) = KL(p∥w) ≥ 0. This proves maximal entropy on the stated support. It does not imply optimal perceived smoothness.

Each class has mass ¼ at every width. Hence the two-dimensional product filter assigns mass 1/16 to each reduction phase and retains the repeated-tile cancellation of §3 before rounding, away from borders. The 128-period counterexample remains. For an opaque input one may mix neighboring filtered values a and b using t = (σ²−a²)/(b²−a²), where a and b denote their target widths. The effective kernel has the requested second moment and the same class masses. Its shape generally differs from filtering directly at σ. The optional two-draw implementation quantizes t to 8 bits. The live tests below used fixed levels without interpolation.

**Implementation.** The [Flutter pipeline](lib/src/hyperblur_atlas.dart) reduces once, then [one shader](shaders/hyperblur_atlas.frag) filters horizontally into independent strips and vertically within each strip. The spectral route uses one reduction pass and the dense route uses three (4×4, 4×4, 2×2 blocks). Two guard texels on each side make the eight-level 4K atlas 124×576. The number of offscreen draws stays fixed while the filtered area grows in proportion to level count. A union clip and one drawAtlas call suffice for disjoint object bounds. Overlapping bounds can require separate clipping. The tests check 897 requested widths, odd input dimensions, both axes, registration, corners and ownership.

### 7.10 The live cost of depth

In [Depth in motion](https://rahiche.github.io/hyperblur/demos.html?clip=live-depth), 50 pairs of droplets join and split over a fresh full-resolution image each frame. Each pair uses one of eight widths, 48 to 104 in steps of eight. Shape computation, lights, particles, labels and compositing run during measurement. The application measures a 10–90% edge width through each renderer before timing, then adjusts engine settings toward 2.5631σ. Readback and recording are disabled during timing. See [protocol and commands](benchmarks/focus) and [raw frame logs](benchmarks/results/focus).

The longer comparison uses three shuffled rounds per device with 24 warmups and 450 measured Flutter frames per method per round. Each entry gives **app frames/s and median raster ms**, taking the median across rounds. Mac runs use profile mode. Android runs use release mode on physical Firebase Test Lab devices. The Pixel viewport was 2142×960 and the Galaxy viewport 2343×1080. The Mac used 3840×2160. Times can include back pressure from asynchronous work. Frame cadence uses Flutter vsync-start timestamps. We did not measure presentation or battery drain.

| Eight strengths | M3 · 60 Hz | Pixel 9 Pro · 120 Hz | Galaxy A14 5G · 90 Hz |
|---|---:|---:|---:|
| Spectral atlas | 60.0 / 1.69 | 120.0 / 3.26 | 50.8 / 8.68 |
| Dense atlas | 60.0 / 5.77 | 120.0 / 3.26 | 49.4 / 8.38 |
| Flutter image filters | 60.0 / 2.60 | 120.0 / 5.13 | 28.0 / 34.64 |
| Flutter on the same dense grid | 60.0 / 9.79 | 119.8 / 2.09 | 48.7 / 6.36 |
| Flutter at one eighth per axis | 60.0 / 2.32 | 119.8 / 3.00 | 38.0 / 7.96 |

The shared-grid control reuses the package's dense reduction, guards and batched drawing, replacing the custom separable passes with eight Flutter image filters. The Galaxy gain over ordinary filters largely survives that substitution. On the Pixel the control had the lowest median raster time, but p95 Flutter totalSpan reached 11.37 ms versus 8.28 for the dense atlas. The Galaxy dense atlas had a p95 raster time of 29.07 ms versus 7.61 for the control. Similar throughput can hide different frame pacing. In the separate short comparison, eight stacked backdrop filters achieved 81.2 app frames/s on the Pixel and 21.6 on the Galaxy. Their compositing semantics differ.

**Two tests of headroom.** In a new session we switched only the blur work, including its clip and fill, on and off. The table gives the median of four paired differences in median Flutter raster milliseconds. Each half used 200 measured frames, with order reversed each round. A negative difference is possible due to scheduling and pipelining. Such differences cannot be interpreted as isolated GPU execution times.

| Method | M3 | Pixel | Galaxy |
|---|---:|---:|---:|
| Spectral atlas | 0.175 | 0.291 | 0.421 |
| Dense atlas | 3.550 | 0.237 | 0.298 |
| Image filters | 0.159 | 1.290 | 26.286 |
| Shared grid | 6.427 | 0.064 | −1.869 |
| Eighth scale | −0.510 | 0.352 | −1.045 |

A separate two-round load sweep added identical animated lighting layers. At zero and two layers all four Pixel methods reached about 120 app frames/s. With four layers the spectral atlas reached 110.4, dense 96.6, ordinary filters 103.8 and eighth-scale filters 107.8. With eight layers those rates fell to 82.3, 80.8, 79.0 and 69.9. On the Galaxy the spectral advantage over eighth-scale filtering narrowed from 51.0 versus 36.1 with no layers to 17.4 versus 16.7 with eight. Extra full-screen work eventually dominates. These short measurements are sensitive to scheduling, frequency and device state.

**Stability checks.** In the extended sessions the largest relative edge-width errors across all eight levels and three machines were 4.3% for spectral, 3.7% for dense, 1.8% for ordinary filters, 7.3% for the grid control and 6.5% at eighth scale. For each of eight translations and eight levels, we measured the average of a central 256×8 patch. A translated one-pixel vertical comb should average 7.97/255. Both atlases and the grid control stayed within one code. Ordinary filters ranged from 0 to 64 and eighth scale from 0 to 123.6 across the tests. The aligned spectral mask should average 15.94/255. The sparse result ranged from 0 to 255, while dense and the grid control stayed within one code. These are synthetic probes. The recordings show the sparse path and do not establish subjective parity. For unknown repeating textures we recommend dense reduction.

### 7.11 Fewer levels for continuous blur

[Move the glass and inspect the error](https://rahiche.github.io/hyperblur/levels.html) in an independent JavaScript implementation.

Can a bounded bank of nonnegative, separable filters represent every width between 48 and 104 pixels? We want a uniform error guarantee even on a worst-case reduced image. Approximation across scales is well established. [Perona](https://doi.org/10.1016/0262-8856(92)90011-Q) describes constructing a finite kernel basis and interpolation weights to approximate continuous scale and orientation families. [Köthe](https://kogs-www.informatik.uni-hamburg.de/publikationen/pub-koethe/continuousScaleSpace.pdf) constructs a continuous scale-space approximation. [Baek and Jacobs](https://www.graphics.stanford.edu/papers/spvarying/spvarying.pdf) approximate spatially varying Gaussian filtering using spatially invariant filters. Kindlmann et al. also study scale interpolation using cubic Hermite splines. [Sampling and Visualizing Creases with Scale-Space Particles, §3.2.1](https://people.cs.uchicago.edu/~glk/ssp/kindlmannVis09Particles.pdf#page=4). We investigate a narrower question about **how many blur levels are required for a uniform channel-error limit when interpolating by variance**.

**Target and input.** The variance v is σ²/1024 − ¼ in [2, 165/16]. We check two separate 23×23 probability kernels K(v), each formed as a product of two identical one-dimensional filters. The first is the phase-balanced kernel of §7.9. The second is a discrete Gaussian proportional to exp(−λi²) normalized over the whole support −11…11. In both, λ is chosen to give actual second moment v after normalization. Thus the second target has one class of mass 1 instead of four classes of mass ¼. It lacks the phase cancellation property. The two families use separate coefficients and have the same level counts. Neither target includes the source reduction step.

**Model.** Store one filtered grid per knot at fixed, strictly increasing variances spanning exactly the interval, including its endpoints. For a request v between adjacent knots u and w, blend the two stored values with weight (v−u)/(w−u), either exact or rounded to the nearest multiple of 1/255. The latter can perturb variance. At every coarse grid point we require worst absolute channel error at most ε from K(v), for **all** reduced inputs in [0,255] and all v. All arithmetic other than the specified weight rounding is real. Each row below uses its own bank.

| Allowed error ε in 8-bit codes | Minimum using unmodified levels | Minimum allowing fitted levels | Fewer stored levels |
|---|---:|---:|---:|
| 1 | 9 | 7 | 22.2% |
| 2 | 7 | 5 | 28.6% |
| 4 | 5 | 4 | 20.0% |

* **Unmodified** means each stored filter is exactly K(u). Its lower bound also applies to arbitrary nonnegative mixtures of unmodified levels with weights summing to one and exact mean variance v.
* **Fitted** means we may change the stored kernels. Our construction retains separability, symmetry, nonnegativity, class masses and assigned variance. The adjacent-blend lower bound needs none of those restrictions on the stored values. It even allows arbitrary image-dependent values at each fixed knot. Both endpoints and the stated interpolation rule are essential.

The guarantee isolates interpolation on a common grid. The upper bound extends through identical clamped boundaries and bilinear spatial reconstruction by convexity, even when every output pixel requests a different width. The lower bound concerns grid values before spatial reconstruction. The theorem gives no bound on source aliasing, hardware arithmetic, human perception or agreement with a full-resolution Gaussian.

**Design.** The worst error for probability kernels A and B is D(A,B) = 255 ‖A−B‖₁/2. The binary input supported on positive entries of A−B attains it. Interpolating ordinary levels has zero error at each knot and can have much larger errors between them. We allow error at the knots to lower the maximum in between. With z = i²/u, each fitted marginal uses weights proportional within each residue class to exp(−a z − b z²), normalized to equal mass per class. Bisection on a restores variance u. A [numerical search](benchmarks/scale/search.py) adjusts interior widths and the quartic coefficients b to reduce the largest sampled D. It finds candidates only. After rounding the one-dimensional weights to multiples of 2⁻²⁴ we restore the class sums and endpoint variances in integers, and use actual rounded moments for interior knots. The [published tables](lib/src/hyperblur_scale_tables.dart) are the objects checked by the proofs.

**Sufficiency.** Write x = exp(−λ). For a fixed pair of residue classes, K(x) assigns probabilities proportional to x raised to i²+j². For x₀ ≤ x ≤ x₁ the likelihood ratio against the left endpoint increases with this statistic. Thus the positive difference set is an upper tail. Every upper-tail probability is nondecreasing with x, so the conditional total variation between x₀ and x is at most that between x₀ and x₁. The class pairs have disjoint support and fixed masses (1/16 or 1). Summing gives the same inequality for K. The second moment v(x) is increasing by §7.9.

The [integer verifier](benchmarks/scale/certificate.py) starts with x in [½,1], which brackets the requested variances. For an interval let [s,t] enclose the intersecting variances and let G be the piecewise affine interpolant. A bound for all points in the interval is

```text
D(K(x₀), G(s)) + D(K(x₀), K(x₁)) + L(t−s) + max adjacent D / 510 .
```

Here L bounds the largest D per unit variance on any segment. The last term bounds blend rounding. Drop it for exact mixtures. At each dyadic endpoint the verifier evaluates integer powers, then rounds reference probabilities down in units of 2⁻⁴⁴. For Q = 2⁴⁴, this changes a marginal's mass by at most 23/Q, its moment by at most ∑ i²/Q and the product's ℓ₁ distance by at most 46/Q. The verifier includes these errors and bisects until all intervals pass, covering the continuum. For the controls we start with logarithmic spacing and take the actual moments of the rounded tables as knots. To cover *exact* K at each such knot as well, the verifier brackets its parameter between dyadics of denominator 2³⁸ using the moment error bound. The distance from the rounded filter to K is bounded by its distance to the left reference plus the distance between references, with truncation errors added. Convexity lets us add the maximum of these knot corrections once to the interpolation estimate. This proves sufficiency for both the rounded control and the unmodified family.

**Necessity for unmodified levels.** The [verifier](benchmarks/scale/necessity.py) supplies disjoint open gaps in variance. For each gap it constructs a binary input with values 0 and 255, and an affine function ℓ. Let f(v) be the input’s response to K(v). The verifier checks f(v) ≥ ℓ(v) everywhere outside the gap, and f(v) < ℓ(v) − ε on a closed interval strictly inside it. It uses integer subdivision with the same variation bound, using that an event’s probability difference is at most total variation. If there is no knot in the gap, any convex mixture with mean variance v yields at least ℓ(v). This contradicts the error limit inside. Seven, five and three disjoint gaps force that many interior knots at ε = 1, 2 and 4 respectively. Add two endpoints.

**Necessity even with arbitrary fitted levels.** Use gaps at tolerance **2ε**. Suppose no knot lies in one such gap. The two knots u and w spanning it each have to meet the ε limit when requested directly. Their stored responses on the witness input therefore lie at least at ℓ(u) − ε and ℓ(w) − ε. Their linear interpolation at v is at least ℓ(v) − ε. But f(v) < ℓ(v) − 2ε in the certified interior interval. This violates the error limit. The five, three and two disjoint gaps for tolerances 2, 4 and 8 force the fitted counts in the table, matching the constructions.

**Why rounding cannot evade either adjacent lower bound.** Let v′ = u + (w−u) round(255(v−u)/(w−u))/255. Each certified interior interval has length strictly greater than (165/16−2)/510. On every segment, a connected stretch where ℓ(v′) < ℓ(v) has length at most (w−u)/510, since the roundoff has one unfavorable sign for at most half a step. Thus there exists v in that interval with ℓ(v′) ≥ ℓ(v). Apply the preceding argument at this v, evaluating the interpolated line at v′. This covers any tie convention at the midpoints. It does not constrain nonlinear weights, higher-order interpolation, freely varying knots, or schemes that only accept a discrete list of requests.

### 7.12 Native per-pixel width maps

The [Metal and CUDA implementations](benchmarks/scale) accept a full 3840×2160 image and an 8-bit map of requested widths. Two separable passes write a half-float 3D texture. Each output pixel looks up a slice coordinate by width and takes one trilinear texture sample to combine spatial and scale interpolation. The host supplies coefficients and lookup tables in advance. The Flutter package uses a packed 2D atlas with per-region weights instead. The native measurements do not establish Flutter frame savings.

The comparison uses logarithmically spaced controls and the same 12 bilinear lookups per filtering axis. For each device, three process runs included 11 shuffled rounds of 12 invocations per case after two warm-up rounds. Four resident input images and maps cycle during timing. We report medians of process medians in microseconds. The filters column measures the two passes on a ready grid. Full columns include reduction and drawing every output pixel. Timing excludes input generation, CPU readback and presentation.

| GPU | Levels | Filters | Sparse full | Dense full |
|---|---|---:|---:|---:|
| M3 | 4 fitted | 16.75 | 624 | 1,035 |
| M3 | 5 log | 19.93 | 612 | 1,010 |
| M3 | 5 fitted | 19.88 | 613 | 944 |
| M3 | 7 log | 26.21 | 627 | 1,048 |
| M3 | 7 fitted | 26.25 | 637 | 949 |
| M3 | 9 log | 32.45 | 637 | 1,076 |
| L4 | 4 fitted | 10.24 | 224 | 349 |
| L4 | 5 log | 12.20 | 222 | 351 |
| L4 | 5 fitted | 12.12 | 223 | 350 |
| L4 | 7 log | 14.34 | 225 | 350 |
| L4 | 7 fitted | 14.25 | 229 | 352 |
| L4 | 9 log | 17.41 | 232 | 354 |

At the two-code budget, the 5-level design uses 28.6% less storage for the two volumes than the 7-level control. Filter time fell in each run, by 24.0–24.2% on M3 and 14.8–16.1% on L4. Equal-count controls have similar filter times. The smaller volumes do not reduce the number of output pixels. Full-frame differences changed sign across M3 runs. On L4 each full-frame difference in this pair was below 1% in magnitude. The first and subsequent L4 processes ran in two cloud jobs. These are repeated measurements, not independent hardware samples.

The scalar check recomputes the requested filter on each GPU's actual reduced grid. For each method and reduction it tests 4,096 positions in each of four synthetic images, covering all 256 width codes. It includes sampler and output quantization. The maximum observed channel differences for the 4, 5 and 7 fitted levels were 1.97, 1.41 and 0.96 codes (rounded up) respectively. These measurements complement the real-arithmetic proof and do not validate unseen images. [Raw trials](benchmarks/results/scale) include same-count controls and a twelve-level comparison.

### 7.13 Continuously changing glass on three devices

[Watch the moving widths](https://rahiche.github.io/hyperblur/demos.html?clip=depth-five) or inspect [all sessions and commands](benchmarks/focus#continuous-width-control-experiments). Each pair i now requests σ = 76 + 28 sin(1.7πt/4 + 2.4i) physical pixels. The 100 droplets still merge and separate, with fresh full-size input every frame. Changing width requires only changing draw weights once a field is ready. We recompute the field on each frame because the background also moves.

**Matching the comparison.** The final paired study uses the same guarded reduction, the same nominal knot positions and the same two atlas draws for each matched pair. The control substitutes a Flutter image filter for each stored level. Equal nominal settings produced 10–90% edges over 20% narrower than intended in a preliminary run. We therefore measure eight edge widths in the actual rendering path and select the best of 13 global multipliers for each engine control before timing. All reported engine settings in this study are within 6.6% of their targets. This aligns apparent scale without guaranteeing the same kernel or a worst-case interpolation bound for the engine.

The table gives **Flutter app frames/s and median raster milliseconds** in the enabled halves. Four rounds alternate order within each on/off pair. Each half discards 24 frames and measures 200. The Mac uses a 3840×2160 viewport. Both phones use the viewports in §7.10. Input generation and glass remain active while the blur is off.

| Method | M3 | Pixel 9 Pro | Galaxy A14 5G |
|---|---:|---:|---:|
| Five fitted, explicit reduction | 60.0 / 5.79 | 119.4 / 3.18 | 47.4 / 8.90 |
| Five fitted, bilinear reduction | 60.0 / 2.16 | 119.5 / 3.41 | 48.0 / 8.97 |
| Five fitted, Gaussian target, bilinear | 60.0 / 2.13 | 119.2 / 3.37 | 48.1 / 8.82 |
| Flutter at five phase-balanced knots | 60.0 / 2.08 | 120.0 / 3.28 | 47.2 / 8.81 |
| Seven unmodified, bilinear reduction | 60.0 / 2.21 | 120.0 / 3.60 | 47.9 / 8.87 |
| Flutter at seven logarithmic knots | 60.0 / 7.32 | 119.5 / 2.84 | 46.8 / 7.65 |

The bilinear path composes an 8× reduction with a 4× reduction, replacing explicit 4×, 4× and 2× passes. A hardware lookup between four texel centers implements their average in the ideal model. This familiar optimization covers the full source. On the M3 the same five-level comparison in a separate three-round session also favored bilinear reduction (2.19 versus 5.90 ms). The Pixel and Galaxy did not reproduce the Mac raster gain. At five matched widths, the Flutter control had slightly lower median raster time on **all three devices**. The §7.11 level count advantage holds for the certified interpolation problem. Timing alone does not establish an advantage at the looser visual threshold.

The medians of the paired on-minus-off raster differences were −0.688, −1.203 and +0.835 ms for five fitted levels with bilinear reduction on Mac, Pixel and Galaxy respectively. For Flutter at the same knots these were −0.762, −1.167 and +0.482 ms. Negative measurements rule out interpreting the subtraction as isolated blur time. On Galaxy the five-level HyperBlur off halves reached 58.2 frames/s versus 48.0 with blur. The complete scene reveals a cost even where raster timing is misleading. [Raw frame timings](benchmarks/results/focus) include all repetitions, frame gaps and slower cases.

**Drawing the shape.** A [separate shader](benchmarks/focus/material.frag) evaluates the implicit Cassini oval, tint, approximate distance to the edge and reflections while reading the two levels. This changes the shape renderer. In a separate three-round session of 240 frames per method, Pixel raster time dropped from 3.11 to 1.52 ms at about 120 frames/s. Galaxy cadence rose from 48.0 to 53.7 frames/s. Using the same shader with eight Flutter grid filters reached 52.0 on Galaxy. The Mac slowed from 60.0 to 52.9 frames/s (2.17 to 17.45 ms raster). Intersection over union of the affected masks with the path-based five-level version ranged from 96.3% to 97.8% in one fixed pose. This is an implementation tradeoff. [The shader recording](https://rahiche.github.io/hyperblur/demos.html?clip=liquid-focus) uses slightly different glints and rim coverage.

### 7.14 Bounding shimmer under translation

[Move a worst-case pattern](https://rahiche.github.io/hyperblur/benchmarks.html#tracking). A width change and a texture moving under fixed blur have different failure modes. For a fixed grid and fixed sample point, a single adjacent transition in the rounded blend changes the channel by at most D(A,B)/255 for neighboring filters A and B. The [integer check](benchmarks/scale/motion.py) bounds this by 0.214 codes for all six fitted banks. A fast animation may cross many such steps. Texture motion can cause much larger changes.

Shift dependence of sampled representations and prefiltering are established topics. See [Simoncelli et al., Shiftable Multiscale Transforms](https://www.cns.nyu.edu/pub/lcv/simoncelli91-reprint.pdf) and [Zhang, Making Convolutional Networks Shift-Invariant Again](https://proceedings.mlr.press/v97/zhang19a.html). Here we calculate an exact worst-case tracking error for a particular renderer, then choose the source average under cost and variance constraints.

**Metric.** Translate an arbitrary scalar image in [0,255] by an integer d horizontally. Compare the filtered value at pixel center x with the filtered value at x+d in the translated image, at the same width. Work in the interior, with real arithmetic and the five-level phase-balanced bank. For a given position let R(x,i) denote the one-dimensional coefficient of source pixel i after reduction, residual filtering and linear reconstruction at x. The maximum change at a stored knot is

```text
255 / 2 × sum over i of |R(x,i) − R(x+d,i+d)|.
```

The y-axis weights are identical in the two frames, nonnegative and sum to one. Thus the one-dimensional result is exact for arbitrary two-dimensional inputs. A vertical bar mask on positive differences attains the bound. Mixtures cannot increase the maximum by convexity, and every knot is available. A shift of 32 pixels relabels the grid. Reversing the shift exchanges the frames. Hence checking all 32 phases, all five knots and d = 1,…,16 suffices. The same argument holds for vertical motion. Diagonal motion, fractional shifts, varying width between frames, motion blur, hardware errors and finite borders are outside this bound.

**Source overlap.** Compute the same 8×8 averages as before. For each output cell, use eight consecutive averages per axis, centered on the original 32-pixel tile. Each one-dimensional weight vector is symmetric, nonnegative, and gives ¼ to each of the four bin indices modulo four. This last constraint preserves every 32-periodic row mean. The first four entries are a, b, ¼−b, ¼−a, followed by their reversal. Their extra variance over a box is 1536a + 512b square pixels. Matching the triangle's 96 gives b = 3/16 − 3a. This increases nominal σ 48 to about 49.0 in the phase-averaged model. It does not change the interpolation guarantee relative to the newly reduced grid. The overlapping pass takes sixteen bilinear reads per grid cell versus four for the nonoverlapping pass.

| Reduction | a | Worst change out of 255 |
|---|---:|---:|
| Nonoverlapping box | Separate baseline with a = b = 0 | 31.17959 |
| Discretized triangle | 1/32 | 9.68570 |
| Fitted overlap | 538306 / 2²⁴ | 9.63271 |

**Near-optimality within the stated family.** At a fixed knot, the signed response to any vertical pattern is affine in a. The [integer verifier](benchmarks/scale/overlap.py) constructs two binary inputs using the signs of the differences near the candidate at phase 16, displacement 12, first knot. Their slopes have opposite signs. A convex combination cancels the slopes and gives a constant lower bound of 9.63271218, rounded down. Enumeration gives an upper bound of 9.63271368, rounded up, for the candidate. The gap is below 0.000002 codes. Allowing more bins, different variance, nonlinear recovery or different reconstruction changes the optimization problem.

**Checks in the real rendering path.** Three separate sessions on M3, Pixel and Galaxy used the generated box, triangle and fitted stress patterns, in that order. On the first, all three devices measured a change of 31 with plain reduction and 1 with either overlap. On the other two the Mac recorded 8 and 8 with plain reduction versus 9 and 9 with either overlap. Both phones measured 9 and 10 versus 10 and 10. This is a worst-case improvement with small regressions on some inputs. The fitted rule improves the triangle's theoretical maximum by only 0.55%, and the three hardware probes did not resolve the difference.

In the live 100-drop session, median app rates for box, triangle and fitted overlap were 60.0, 60.0 and 60.0 on Mac, approximately 120 for all three on Pixel, and 48.2, 48.0 and 48.2 on Galaxy. Corresponding median raster times were 2.19, 2.35 and 2.13 ms on Mac, 2.30, 2.42 and 2.41 on Pixel, and 9.74, 9.87 and 10.07 on Galaxy. Three shuffled rounds of 240 frames per case measure throughput separately from pattern readbacks. These tests support offering overlap for stability. They give no basis for claiming a perceptible advantage over the triangle.

### 7.15 Sparse sampling with a sharp smoothness bound

A sparse tile can fail completely on unrestricted content. Can we give a stronger answer when brightness varies smoothly? We can for a particular class of inputs and designs. The metric measures how much the **horizontal slope changes between neighboring rows**, in each color channel. The result applies to all 16-sample rules built by translating one column permutation by all four-bit XOR shifts. It excludes irregular locations, nonuniform weights and temporal methods.

**Tile model.** Let $B_{ij}$ be the average of a disjoint 2×2 block in a 16×16 array. Choose a column permutation $P$ and use one block per row, at column $P(i) \mathbin{\mathrm{xor}} s$ for phase $s$. For prefix sizes $u,v$ between 1 and 15 let $C_s(u,v)$ count selected blocks in the first $u$ rows and $v$ columns. Define

$$
D_s(P)=\sum_{u,v=1}^{15}|16 C_s(u,v)-uv|,\qquad
M=\max_{i,j<15}|B_{i+1,j+1}-B_{i+1,j}-B_{i,j+1}+B_{i,j}|.
$$

The absolute tile-mean error is at most $M D_s(P)/256$. To see this, give each block signed mass $(16 I_{ij}-1)/256$ with $I$ its selection indicator. Each row and column sums to zero. Summation by parts in both axes pairs each prefix mass with the mixed difference immediately beyond that prefix. Taking absolute values gives the bound. To attain it, assign each mixed difference magnitude $M$ with the sign of its prefix mass, then integrate twice with a zero first row and column. This is sharp for the mixed-difference constraint alone. A fixed finite color range can restrict the extremizer. The bound carries through positive normalized filtering and reconstruction compared to the same dense grid pipeline, using the largest $M$ over contributing tiles, before quantization. It gives no general bound on temporal variation or on deviation from an ideal Gaussian.

**Finite optimum.** The [integer search](benchmarks/scale/minimax.cpp) proves

$$
\min_{P}\max_{s}D_s(P)=1392.
$$

Thus the multiplier is **5.4375**. The spectral rule scores 1500/256 and bit reversal 2048/256. With mixed differences bounded by 0.25 codes the new worst-case guarantee is 1.36 codes, compared with 1.47 and 2.00. This is a discrete discrepancy criterion. Related work includes [digit-shifted Hammersley sets](https://arxiv.org/abs/1410.4315). The search covers the stated finite set.

For verification let $S$ be the unordered set of the first $k$ columns. Its contribution $d_s(S)$ to $D_s$ depends only on the set, since $u=k$ and XOR acts columnwise. A dynamic program over 65,536 subsets computes the minimum total across phases by adding $\sum_s d_s(S)$ to the minimum over all one-column deletions of $S$, starting from zero. The minimum is 22,240, or 1390 per phase, attained by $2^{32}$ permutations. All scores are even because the sum of $uv$ is even. A maximum below 1392 would force every score to equal 1390. It therefore suffices to examine the minimum-total paths. Fix the final column to zero by XOR relabeling. For each phase, separately tabulate the minimum cost of a minimum-total path to every subset. Walk backward, discarding a branch if any phase's remaining lower bound plus accumulated score exceeds 1392. Nine normalized minimum-total permutations survive. Every one has maximum 1392.

**From tile to image.** Among those nine we used the following tables, indexed as in §3. The 16 tile phases still partition the 256 footprints, so the interior cancellation result for repeated 32×32 inputs still holds with phase-balanced weights. Cubic moment exactness was not imposed.

```text
P = [6,10,1,13,8,2,15,5,3,9,4,14,11,7,12,0]
A = [0,15,6,9,3,12,5,10,13,2,11,4,14,1,8,7]
column = P[row] XOR A[4 * (tileX mod 4) + (tileY mod 4)]
```

We tried all 440 invertible binary linear phase maps whose differences from the identity, spectral and shifted reversal phase maps are invertible. For each of the 3,960 candidates, correlate its 64×64 footprint mask against each of those three earlier layouts at all cyclic whole-footprint offsets. Choose the least maximum deviation in intersection count from 16, then least summed squared deviation, then lexicographic order. The winner has peak deviation 10. These prior masks informed selection. They are development tests.

**Other controls.** The separate shuffled rule takes one footprint in each 4×4 stratum of blocks. At stratum $(c,r)$ the coordinates are $(4c+(r+u_c)\bmod4, 4r+(c+v_r)\bmod4)$ with fixed tile-dependent offsets. This is a structured variant of multi-jittered sampling (Chiu, Shirley and Wang, *Graphics Gems IV*, 1994). It preserves marginals but lacks the periodic cancellation guarantee. An eight-read version can miss whole lines. All four experimental options use hardware linear sampling on supported Flutter runtimes. The explicit spectral path took 3.27 / 3.70 / 9.87 ms of median raster time on Mac / Pixel / Galaxy in the initial speed suite. Replacing four center reads with one bilinear read per footprint gave 2.33 / 3.83 / 9.39 ms. Fewer instructions were insufficient for a consistent frame win.

**Where the approximation holds up.** The [double-precision model](benchmarks/scale/sparse_motion.py) moves native-size 1280×704 crops one pixel left for 32 positions. At σ 48, RGB RMS differences from the dense five-level pipeline were 0.006 codes for the gradient, 0.34 for cards, 1.00 and 1.39 for the two photos, 1.68 for text and 3.67 for small checks. Reversal was better on both photographs (0.88 and 1.14). On checks, the RMS change in the tracked error was 3.62 versus 5.80 for spectral and 8.86 for reversal. The [raw rows](benchmarks/results/scale/sparse-motion.csv) include both endpoint widths, peaks, all 14 scenes and a matching binary mask for every layout. These tests cannot certify perceptual acceptance.

**Device results.** We measured raw frame-to-frame brightness changes on a moving 3×5 checker pattern, tracking the same points across seven horizontal one-pixel steps at eight widths. The table pools squared changes over all eight strips before taking the square root, in codes out of 255. This includes output rounding and differs from the model's dense-relative statistic. Timed runs used the 100-drop scene separately.

| Method | M3 RMS | Pixel 9 Pro RMS | Galaxy A14 RMS | App frames/s in the same device order |
|---|---:|---:|---:|---|
| Spectral, bilinear | 3.82 | 3.43 | 3.50 | 60.0 / 119.1 / 49.7 |
| Shuffled | 2.63 | 2.42 | 2.80 | 60.0 / 119.6 / 49.2 |
| Minimax | 2.23 | 2.15 | 2.06 | 60.0 / 119.1 / 49.5 |
| Dense | 0.00 | 0.15 | 0.00 | 60.0 / 119.5 / 48.2 |
| Flutter on dense grid | 0.00 | 0.20 | 0.00 | 60.0 / 120.1 / 47.0 |
| Blur disabled | — | — | — | 60.0 / 120.0 / 58.2 |

The minimax layout reduced checker RMS by 42%, 37% and 41% versus the bilinear spectral control. It lost at some individual widths, including 48 and 88 on Pixel. The minimax mask itself still moved from 0 to 255 on Mac and Galaxy and 0 to 254 on Pixel. Dense measured 16 throughout. **A matching texture can still flash severely.** Use sparse sampling only on known backgrounds. [Explore the layouts](https://rahiche.github.io/hyperblur/benchmarks.html#sparse) or [watch the recorded scene](https://rahiche.github.io/hyperblur/demos.html?clip=minimax-glass).

### 7.16 Computing just the visible region

Region-of-interest propagation is established practice, including in [Core Image](https://developer.apple.com/documentation/coreimage/ciimage/regionofinterest%28for%3Ain%3A%29). We derive the support for this grid, preserve the original sampling phase and measure the effect independently of changing the sampler. At pixel center $p$ the coarse coordinate is $p/32+1.5$. Keep both linear neighbors and 11 additional cells per side for the filter. Overlap needs one more source cell. Clamp the range to the original guarded grid. No input resize or source crop copy is needed.

In Metal the top 270 rows of a 3840×2160 frame use grid rows through index 10. Reduction and horizontal filtering need just the first 22 rows, and vertical filtering the first 11. The partial dispatch retains the full allocations. The final pass writes the same 1,036,800 pixels with or without restricted preparation. We overwrite the buffers with a different frame before checking each strip against a full render. Every byte matched for all four frames and six reducers. This test isolates a rectangular output without UI composition.

| M3 GPU ms | Preparation only | Full 4K | Top strip | Top strip with restricted preparation |
|---|---:|---:|---:|---:|
| Dense | 0.385 | 1.066 | 0.466 | 0.187 |
| Spectral | 0.132 | 0.620 | 0.196 | 0.104 |
| Shifted reversal | 0.133 | 0.647 | 0.197 | 0.105 |
| Shuffled | 0.128 | 0.638 | 0.188 | 0.104 |
| Minimax | 0.127 | 0.620 | 0.190 | 0.102 |
| Shuffled eight | 0.081 | 0.643 | 0.143 | 0.087 |

The table uses the last six-method suite, three process medians of 11 batches of 12 invocations. Dense restricted preparation saved 60–65% on the strip in each process (rounded). Minimax saved 46–47% relative to its own unrestricted preparation and about 45% relative to restricted dense at the median. Other 16-read rules were close. Full-image times varied more, including 0.613–0.811 ms for minimax. The [archive](benchmarks/results/scale) also contains the two earlier five-method suites. Restricted dense saved 58–61% in the earlier region suite. The first suite only restricted the final draw.

The Flutter implementation allocates a smaller grid and uses its entire retained rectangle in both filter passes. Eight rounded controls occupy the bottom eighth of a moving full-size background. On Mac the atlas shrank from 72 to 23 rows per level. The dense path's median scene raster time moved from 2.25 to 2.18 ms on Mac, 1.27 to 1.10 on Pixel and 4.53 to 4.27 on Galaxy. The shuffled path moved from 2.96 to 2.88, 1.11 to 1.27 and 6.96 to 6.29 ms. At one pose, sampled channel differences from each method's full atlas were at most 0, 1 and 1 on the respective devices. On Galaxy, local shuffled reached 57.8 frames/s versus 56.4 for local dense, 54.1 for Flutter on the full dense grid and 60.0 with blur off. Flutter's raster time was lower at 4.15 ms. The [live trials](benchmarks/focus) support a storage saving and mixed frame costs. Scheduling effects, including the high cost reported in some clear trials, preclude treating Flutter raster time as GPU blur time.

### 7.17 A local area budget for reuse

Suppose a compositor knows which pixels may have changed since the last blur. We call this set *damage*. Moving a glass panel changes where we draw. It need not change the input. A blinking cursor changes the input but can have very little influence on a wide blur. Reading the image to discover that distinction would itself be expensive. The following test uses the declared damage alone.

**One rectangle.** For the dense, nonoverlapping box reduction, let $u_i$ and $v_j$ be the fractions of the 32 horizontal and vertical positions in cell $(i,j)$ covered by the respective intervals. Count clamped pixels with multiplicity, including in the guards. Write $H_k$ for the positive, clamp-extended 1D convolution at stored level $k$. In units of one premultiplied 8-bit channel the sharp maximum change anywhere in the stored atlas is

$$E = 255 \max_k \left(\lVert H_k u\rVert_\infty \lVert H_k v\rVert_\infty\right).$$

The change in a block mean is at most $255 u_i v_j$. Positivity preserves this inequality, separability gives the product, and changing the entire rectangle from black to white attains all the inequalities simultaneously. Peak coordinates may differ between levels. Within a level the tap sequence is symmetric and nonincreasing with distance, so the peak lies inside the occupied interval on each axis. Spatial bilinear sampling and interpolation by variance are convex and cannot increase this bound.

**Scattered edits.** Suppose damage avoids the first and last pixel on each axis. Let $a_{ij}$ bound the number of damaged source pixels in a cell. Extend by zero through the guard cells. Let $M$ be the largest sum of $a$ in any four consecutive columns and four consecutive rows, including windows crossing a multiple-of-four boundary. Then the extra channel error from reusing the old atlas everywhere obeys

$$E \le 255 M / 16384.$$

To see why, each symmetric phase-balanced row $h$ can be factored as $h = b * q$, with $b = (1,1,1,1)/4$ and $q$ a probability vector. Equal mass in the four residue classes makes the polynomial of $h$ vanish at the three nontrivial fourth roots of unity, hence it is divisible by $1+z+z^2+z^3$. With indices starting at the left end, $q_i=q_{i-4}+4(h_i-h_{i-1})$ with zeros to the left. This is nonnegative through the increasing half. Symmetry of the quotient covers the other half. The [integer verifier](benchmarks/scale/update_report.py) checks all 16 fitted rows for the 4, 5 and 7 level banks. Applying the two box factors first averages the damage counts over a 4×4 window. The remaining two positive factors cannot raise the maximum. Dividing by the 1,024 source pixels per cell proves the result. The constant is sharp on a large interior patch with the same $M$ damaged pixels in one cell per 4×4 period for $M\le1024$. Each 4×4 window then contains $M$. This argument does not extend automatically to Gaussian banks, overlapping reduction or sparse samples.

At tolerance two, 128 damaged pixels per window pass and 129 exceed the budget. The [Flutter cache](lib/src/hyperblur_cache.dart) rounds bounds outward, maintains a bounding box per touched tile and updates the 16 window totals containing it. Each skipped edit stays in the union relative to the last refreshed atlas. Repeated changes at the same position consume no extra area. Replicated edges force refresh in the scattered test. Unknown damage or a size change also forces refresh. A refresh can patch the affected grid and refilter it, or rebuild from the source. The latter is the default.

These bounds apply to the difference from a fresh **dense box atlas in real arithmetic**. Changes between two approximated frames can differ from fresh motion by up to the sum of their bounds. The result neither establishes a visibility threshold nor covers quantization, shader precision, compositing or misreported damage.

**Live validation.** We recorded 39,204 Flutter frame samples across two suites on the same three devices as Section 7.15. Each condition ran three times in shuffled order with 24 warm-up and 132 measured frames. The source was regenerated at the actual viewport resolution. The 100 droplets kept moving in every condition, including blur off. The engine control uses five calibrated Flutter image filters on the same dense grid. Its reuse variant receives the correct schedule for free. [Raw sessions](benchmarks/results/focus) include each frame's action, calibration, mask overlap and separate untimed readbacks.

| Galaxy A14 5G, app frames/s | 10×10 blink | Card every fourth frame | Moving background | Spaced lights | Paired lights |
|---|---:|---:|---:|---:|---:|
| Fresh dense | 48.18 | 48.38 | 47.79 | 48.17 | 48.22 |
| Patch grid | 44.72 | 45.26 | 48.04 | — | — |
| Reuse or rebuild | 50.67 | 50.88 | 48.18 | 49.54 | 47.97 |
| Reuse or patch | 50.67 | 50.45 | 48.18 | — | — |
| Minimax | — | — | — | 49.38 | 49.17 |
| Flutter grid | 47.22 | 47.80 | 47.03 | 47.54 | 47.54 |
| Flutter grid with reuse | 50.66 | 50.45 | 47.22 | 49.59 | 47.40 |
| Blur off | 57.22 | 58.21 | 58.63 | 58.76 | 57.10 |

In the first suite the card occupied 288×160 pixels with the small edit between updates. The decision reused three quarters of measured frames on that workload and refreshed every frame during global motion. Patching increased median Mac raster duration on the blink from 2.12 to 5.48 ms. In a separate 30-frame probe sequence the largest atlas difference for reuse with patching was 2, 4 and 2 codes on the Mac, Pixel and Galaxy. Patching alone reached 4 on Pixel, and reuse with full rebuilds reached 3. Those observed differences exceed the idealized reuse allowance.

The second suite spread 8×16 lights 128 pixels apart or moved alternate columns 96 pixels closer together. All 510 Mac, 136 Pixel and 144 Galaxy lights alternated between black and white. The area test reused every measured spaced frame and refreshed every paired frame. The separate dense comparison peaked at 2 and 0 codes respectively on all devices. Minimax matched these particular light probes exactly. The Pixel and Mac remained near 120 and 60 app frames/s. Flutter with a known reuse schedule essentially matched the Galaxy gain. These timings include asynchronous engine work. For example, Galaxy raster duration rose from 8.28 to 14.18 ms on spaced lights despite higher app cadence. Subtracting these medians would give a misleading isolated blur time. The [two city recordings](https://rahiche.github.io/hyperblur/demos.html?clip=city-lights) use smoothly cycling lights for inspection, separate from the timed stress test.

### 7.18 Exact transport of block sums

Consider a known integer scroll on one axis. The new image agrees with the translated old image wherever they overlap. The incoming edge can be arbitrary. We retain one exact sum per old block, with no need for the old source. This preserves the screen-aligned reduction grid even when the motion is smaller than a block.

**Query bound.** Consider a band of height $B$ containing $C$ complete $B\times B$ blocks. Given only the disjoint old block sums, the worst-case minimum number of individual current pixel values required to return every new block sum exactly after displacement $0<d<B$ is

$$B\big[B+(C-1)\min(d,B-d)\big].$$

For the lower bound, reply with a middle gray value to every query and use the corresponding old sums. Every newly exposed pixel must be inspected. The surviving part of the old boundary block must also be inspected in full. Otherwise an unqueried value can change by one and a discarded pixel can compensate. These two parts together cost $B^2$. Every other old block splits between two new blocks. If both fragments have an unread pixel, opposing unit changes leave the known sum and every answer unchanged while altering two outputs. At least one whole fragment must therefore be read, costing at least $B\min(d,B-d)$ per split block. The argument also covers adaptive choices of which pixels to query.

For attainment, consider positive $d$ where new coordinate $x$ reads old $x+d$. For $d\le B/2$ let $s_i$ be the sum of the last $d$ columns of new block $i$. Then $N_i=O_i+s_i-s_{i-1}$ for $i>0$, with $O_i,N_i$ the old and new sums. Finish the first block by reading its remaining columns. For $d>B/2$, read the first $B-d$ columns instead. Then $N_i=O_{i+1}+s_i-s_{i+1}$, finishing the last block directly. Mirror for negative steps and transpose for vertical motion. A 31-pixel shift thus needs the same number of interior queries as a one-pixel shift. [Executable checks](benchmarks/scale/update_report.py) enumerate every query subset for three small blocks at sizes 2 through 5 and verify 992 signed updates with independent incoming content at size 32.

This result concerns exact block sums in a restricted information model. It excludes guard cells, partial blocks, other cached statistics, memory transactions and approximate algorithms. A texture lookup that combines several pixels is outside the individual-query model. It gives no lower bound on total blur time. Scroll rectangles are established in [DXGI](https://learn.microsoft.com/en-us/windows/win32/direct3ddxgi/dxgi-1-2-presentation-improvements). Running sums are standard in [box filtering](https://www.ipol.im/pub/art/2013/87/). [DeltaCNN](https://openaccess.thecvf.com/content/CVPR2022/papers/Parger_DeltaCNN_End-to-End_CNN_Inference_of_Sparse_Frame_Differences_in_Videos_CVPR_2022_paper.pdf) and [MotionDeltaCNN](https://openaccess.thecvf.com/content/ICCV2023/papers/Parger_MotionDeltaCNN_Sparse_CNN_Inference_of_Frame_Differences_in_Moving_Camera_ICCV_2023_paper.pdf) study sparse differences and reuse with moving cameras in neural inference. The query bound applies to multi-width glass under these conditions.

**Native GPU experiment.** The [Metal implementation](native/metal) sums entering strips once, restores one boundary block per line and rebuilds partial blocks and clamped guards. Two sum buffers and one scratch buffer use 430,528 bytes at 4K. The two-image control instead reads entering and outgoing strips from different frames. Both use the shorter distance to the nearest tile boundary. For each direction and distance we time three process launches, two warm-up rounds and 11 shuffled batches of 12 updates per launch. Each batch cycles four resident full-size images with shifts $0,d,2d,d$ and changing width maps. We report medians of the three process medians in milliseconds including the five-level filter and all 3840×2160 output pixels. GPU times exclude frame generation, CPU encoding, motion detection, initial history creation and presentation.

| Axis · pixels | Fresh bilinear | Fresh integer | Minimax | Two images | Shared strips |
|---|---:|---:|---:|---:|---:|
| Horizontal · 1 | 1.045 | 1.050 | 0.612 | 0.604 | 0.581 |
| Horizontal · 2 | 1.051 | 0.926 | 0.604 | 0.611 | 0.577 |
| Horizontal · 4 | 1.040 | 1.047 | 0.629 | 0.605 | 0.571 |
| Horizontal · 8 | 1.053 | 1.060 | 0.610 | 0.888 | 0.638 |
| Horizontal · 16 | 1.055 | 1.054 | 0.610 | 1.064 | 0.723 |
| Horizontal · 24 | 0.854 | 1.038 | 0.600 | 0.700 | 0.613 |
| Horizontal · 28 | 1.051 | 1.056 | 0.611 | 0.608 | 0.576 |
| Horizontal · 31 | 0.939 | 0.917 | 0.600 | 0.602 | 0.574 |
| Vertical · 1 | 0.919 | 1.043 | 0.602 | 0.621 | 0.578 |
| Vertical · 2 | 1.030 | 0.867 | 0.791 | 0.612 | 0.580 |
| Vertical · 4 | 0.860 | 0.876 | 0.603 | 0.613 | 0.585 |
| Vertical · 8 | 1.047 | 0.945 | 0.612 | 0.704 | 0.811 |
| Vertical · 16 | 0.936 | 0.870 | 0.615 | 0.880 | 0.727 |
| Vertical · 24 | 1.039 | 0.882 | 0.603 | 0.716 | 0.626 |
| Vertical · 28 | 1.045 | 1.055 | 0.642 | 0.618 | 0.775 |
| Vertical · 31 | 0.858 | 0.886 | 0.604 | 0.674 | 0.579 |

Both scrolling methods matched all four fresh integer outputs after 128 alternating updates and matched CPU-computed sums in every guarded cell. This preserves the dense filter's existing approximation and any motion artifacts it has. Across 48 within-process comparisons, shared strips used less GPU time than fresh bilinear in 48, fresh integer in 47, two-image transport in 41 and sparse minimax in 29. Vertical steps of 8 and 28 favored the two-image method by median. Process variation is material. The 28-pixel vertical shared-strip medians were 0.776, 0.775 and 0.591 ms. The 48 comparisons are repeated workloads on one M3, not independent devices. A separate whole-cell horizontal shift matched fresh bilinear after copying grid interiors and updating exposed columns, taking 0.520 versus 0.913 ms.

**CPU experiment.** The [single-thread M3 test](benchmarks/cpu/scroll.cpp) reuses Section 7's sigma-64 filter and corrected ramp. Its block sums are exact dyadic multiples of 1/1024 in float32. A boundary block is recomputed with the dense routine, which repeats its strip reads. Each timed invocation includes the entire 4K draw. We verified every tile and output byte against a fresh dense reference on the four input phases. Three process launches each use 11 shuffled rounds of four frames after two warm-ups.

| Step | Vertical dense | Vertical bit reversal | Vertical strips | Horizontal dense | Horizontal bit reversal | Horizontal strips |
|---|---:|---:|---:|---:|---:|---:|
| 1 | 2.627 | 2.157 | 1.643 | 2.676 | 2.196 | 2.505 |
| 4 | 2.661 | 2.207 | 1.841 | 2.674 | 2.214 | 2.436 |
| 8 | 2.639 | 2.189 | 1.962 | 2.695 | 2.213 | 2.805 |
| 16 | 2.649 | 2.182 | 2.193 | 2.647 | 2.209 | 3.662 |
| 31 | 2.669 | 2.168 | 1.669 | 2.726 | 2.234 | 2.480 |

At one vertical pixel, strips saved 36–38% over dense and 24–25% over bit reversal across launches. Contiguous rows were favorable. At 16 horizontal pixels the first implementation took 7.779 ms. Vectorization reduced this to 3.662 ms, still behind both controls. For this CPU, use a fresh field for broad column changes. The CPU and GPU tests use different filters and should be compared only within each table. [Raw records](benchmarks/results/scale) · [Interactive comparison](https://rahiche.github.io/hyperblur/benchmarks.html#updates).

### 7.19 One changing tile and five blur strengths

For repeated edits confined to a single known interior tile, its changed mean $D$ contributes $D h_k(x)h_k(y)$ to level $k$ at offset $(x,y)$. A fused dispatch measures the changed mean and applies this outer product around the tile. SIMD groups repeat the reduction to avoid a cross-group barrier. Each update starts from an immutable reference atlas, avoiding cumulative rounding. In the fitted five-level bank, more than five cells away along either axis, $255 h_k(0) h_k(j)$ is at most one code for every level. We can therefore leave the tail untouched with that additional ideal error budget. The [integer check](benchmarks/scale/update_report.py) verifies the cutoff.

| M3, microseconds | Prepare | Fixed width map, retained output | Moving width map, redraw all |
|---|---:|---:|---:|
| Fresh dense | 380.33 | 1029.24 | 1038.33 |
| One tile, refilter entire grid | 20.89 | 50.00 | 520.33 |
| Separable, full support | 5.60 | 33.10 | 501.89 |
| Fused, full support | 2.61 | 30.91 | 478.38 |
| Separable, radius five | 4.92 | 13.78 | — |
| Fused, radius five | 2.48 | 11.41 | — |

Fixed-map updates redraw a conservative 800×800 or 416×416 rectangle of a retained 4K target. The reference redraws everything. The relevant incremental comparison is **11.41 versus 13.78 microseconds** at the same cutoff. The additional benefit of fusion with a full redraw is small. Full-support separable matched the fresh render, and both fused variants and the shortened separable variant differed by at most one channel code in the four test frames. A new edit location requires reanchoring or updating all previous affected regions. These are controlled native experiments. No measured live Flutter speedup is attributed to these Metal kernels.

### 7.20 Motion in two dimensions with independent changes

**Information available.** The compositor supplies a partial one-to-one correspondence between old and current pixels. Matched pixels keep their values. Remove independently changed pixels from the correspondence, even when both their coordinates remain on screen. For each disjoint old cell we retain only its sum. A query returns a single current pixel. The target is the vector of sums over a new disjoint partition. No texture compression, retained old pixels, pixel duplication or interpolation is assumed.

Let $n_{ij}$ count old pixels from cell $i$ mapped into new cell $j$. An intact old cell has every pixel mapped. For $N$ current pixels the exact deterministic worst-case query count is

$$ Q = N - \sum_{i\ \mathrm{intact}} \max_j n_{ij}. $$

**Proof.** Read all unmatched new pixels. For each intact old cell skip its largest fragment and recover its sum by subtraction. Read every survivor of any other cell. To prove necessity, supply all old totals and all query answers from a constant midgray image. Any unread independent new pixel can change. Two unread survivors of a single old cell landing in different destinations can change by +1 and −1 without changing any observation. A discarded old pixel can provide the same compensation for any unread survivor. This also forces the count on adaptive algorithms. It includes permutations and nonrectangular damage. Section 7.18 is the one-axis case.

**A weighted extension.** For one scalar linear output, list the coefficient of each unobserved member of an old cell, including zero for a lost pixel. Denote this list by $w_i$. Let $F$ be the unobserved independent new pixels with coefficients $v_p$. For a fixed query set and real channels in $[0,255]$, the sharp worst-case absolute error is

$$ R = 127.5\left(\sum_{p\in F}|v_p| + \sum_i\min_b\sum_{w\in w_i}|w-b|\right). $$

Subtract queried survivors from the known sum. A median $b$ times the remaining sum handles the common coefficient exactly. Substitute 127.5 for the unknown values in the remaining terms. This proves the upper bound. Around the constant 127.5 image, saturate deviations on the two sides of each median with opposite signs. Split ties to make deviations sum to zero, then reverse all signs. The two compatible images are separated by $2R$ in output. The largest row radius is sharp for maximum error across outputs, since the estimator may choose a median per row. The bound holds for discrete channels, with sharpness here proved for the continuous model. For one destination with $u$ of the $r$ unobserved old members in it, the median term is simply $\min(u,r-u)$. This argument specializes classical optimal recovery to disjoint image statistics. It does not establish a lower bound on elapsed time or memory transactions.

**Implementation.** [Metal](native/metal/transport.metal) rounds the known shift on each axis to the nearest whole cell. Each current 32×32 cell has a principal overlap and three other rectangles. Read each of the latter once. Their sums also supply the outgoing pieces of adjacent old cells. Rebuild incomplete cells, replicated edges and principal overlaps whose sources are invalid. Conservative damage and the handling of partial cells can cost more than the ideal minimum.

For a stated upper bound $c_i$ on the number of changed pixels in the old footprint, a reused sum has error at most $255(e_i+c_i)$ per channel if its predecessor was within $255e_i$. Subtracting a changed outgoing pixel or retaining a changed principal pixel each contributes at most 255. All other inputs are fresh. Clamping the inferred principal sum to its feasible range cannot increase the error. Only one previous sum contributes an error to a given output. Store $e_i+c_i$ with that output, or rebuild it and set its count to zero when the new count would exceed eight. The positive unit-mass bank and convex reconstruction propagate at most $255·8/1024 = 1.9921875$ additional ideal codes. This is a conservative repeated-update rule. The single-step weighted optimum above assumes exact prior sums.

**Native 4K results.** Each row below is the median of three process medians on one M3 in milliseconds, including all output pixels with changing blur width. Four resident full-size frames follow a diamond path through $(0,0),(x,y),(0,2y),(-x,y)$. The card changes at a fixed screen location. The last four workloads also flip a pixel per 32×32 world cell outside the card. The two-image control knows each single changed point and uses both frames to correct it. All methods use the same five-level filter. The dense column uses hardware bilinear averages. The fresh reference sums integer codes.

| Step and edits | Fresh integer | Dense | Sparse minimax | Two images | Exact fragments | Capped fragments |
|---|---:|---:|---:|---:|---:|---:|
| 1, 1 | 0.928 | 0.978 | 0.684 | 0.782 | 0.692 | 0.700 |
| 4, 3 | 0.949 | 0.923 | 0.668 | 0.773 | 0.734 | 0.714 |
| 12, 9 | 0.990 | 1.007 | 0.719 | 1.118 | 0.866 | 0.889 |
| 29, 30 | 0.972 | 0.953 | 0.669 | 0.769 | 0.698 | 0.709 |
| 4, 3 · card | 0.992 | 0.937 | 0.666 | 0.766 | 0.704 | 0.708 |
| 0, 4 · card | 0.930 | 0.963 | 0.658 | 0.699 | 0.678 | 0.686 |
| 1, 1 · card and points | 0.933 | 0.927 | 0.656 | 0.768 | 0.987 | 0.728 |
| 4, 3 · card and points | 0.951 | 0.942 | 0.661 | 0.772 | 0.988 | 0.730 |
| 12, 9 · card and points | 0.927 | 0.914 | 0.660 | 1.065 | 0.986 | 0.855 |
| 29, 30 · card and points | 0.917 | 0.919 | 0.656 | 0.761 | 0.975 | 0.722 |

In 18 matched comparisons on the first six workloads, exact fragments saved a median 25.5% over dense and 8.1% over the two-image control, winning all 18 against both. Sparse minimax was faster in 17. With scattered changes in every cell, exact reuse lost to fresh dense. Capped fragments saved a median 21.2% against dense and 5.6% against the two-image control across those 12 comparisons. Sparse was faster in all 12. The capped path differed by at most one output code in these timing scenes versus nine for sparse. In a **separate accumulating test** growing from zero to three, five and eight bright points per cell, the stored error reached $8·255$ and the rounded output differed by up to **three** codes. The two-code ideal bound excludes numerical rounding.

The [checker](benchmarks/scale/transport_report.py) exhausts 6,250 query subsets across 243 tiny correspondences, tests signed coefficients and verifies the recorded checks. The [driver](benchmarks/scale/transport.mm) checks sums against the CPU and pixels against fresh integer output outside timing. Each process uses two warm-ups and eleven shuffled batches of 36 updates per case and endpoint. The timings include neither the initial anchor nor producing the sources, motion and damage information, CPU encoding, readback or presentation.

### 7.21 A conditional midpoint for smooth panning

Consider retaining only the nonoverlapping 8×8 means from the first reduction of a full-size image. During a horizontal pan of $d$ pixels within a cell, let $a=d/8$ and let $z$ be that cell's mean for one channel in $[0,1]$. Express the brightness transferred across its boundary as a fraction of **whole-cell** capacity. Its feasible interval and our estimate are

$$ L=\max(0,z+a-1),\quad U=\min(z,a),\quad P_a(z)=(L+U)/2. $$

The strip can hold at most $a$ and its complement at most $1-a$. Filling either first attains the endpoints. These are the classical [Fréchet–Hoeffding bounds](https://arxiv.org/pdf/1603.03693) on the mass in an intersection. The renderer transfers **one shared estimate** across each boundary before computing all blur levels. A shifted cell gets $z_i-P_a(z_i)+P_a(z_{i+1})$. On grouping four adjacent cells the internal terms cancel. Vertical shifts use the same rule. Reverse motion uses floor division and the positive remainder.

**Conditional optimality.** Fix the exact retained means and allow arbitrary real-valued arrangements inside those cells. The unobserved partial sums vary independently between their two endpoints. Any one blurred sample, including any fixed linear combination across widths and locations, is affine in those partial sums. Each variable may appear in two adjacent cells. Collect its two coefficients before taking the range. Its attainable output interval is centered at the result of substituting the shared midpoints, even when the net coefficient changes sign. Thus **one reconstructed grid simultaneously attains the conditional minimax absolute error of every scalar linear output**. The same grid works for every requested width map independent of the hidden arrangement. This is a single-axis statement in the interior with only cell means observed. Extra queries at edges, correlations, stronger priors and nonlinear postprocessing change the information model.

**Motion and worst-case magnitude.** For a symmetric unimodal normalized one-dimensional kernel $h$ on the 32-pixel grid, the sum of absolute neighboring coefficient differences is $2h(0)$. A boundary has four 8×8 cells in the transverse direction, averaged with a factor $1/16$. Each partial contribution has radius at most $\min(a,1-a)/2$. Combining the shared transfers with the neighboring coefficient differences gives a sharp interior bound in 8-bit units

$$ E_{\rm mid}=C\min(d,8-d),\qquad C=255h(0)/32. $$

Midgray means with extremal strip arrangements attain the bound. Nearest alignment has the same unconditional worst case but can hold still for several steps and then jump. Linear interpolation uses $az$, with worst residual $a(1-a)$, giving $E_{\rm linear}=2Cd(1-d/8)$. For the five-level bank the maximum $C$ is 1.951303. At a one-pixel offset, the two bounds are 1.95 and 3.41 codes. At four pixels both are 7.81. Linear interpolation can be much more accurate on smoothly varying images.

Both endpoints of the feasible interval increase by between zero and $1/8$ on a one-pixel step. So does their midpoint. Each transferred increment is a physically feasible new column. Over a fixed retained interior and fixed width, the change of the ideal prediction in one axial step is bounded by $C$, as for fresh reduction. The bound also spans aligned resets on the same trajectory. It excludes changes to the width map, refresh boundaries and quantization. A bound on the per-frame error still holds for a rectangular reused interior with fresh borders. Restrict the intervening kernel to the reused interval and extend it by zero. The restricted row remains unimodal and its total variation cannot grow. The other axis has mass at most one. Nearest alignment in two dimensions adds the two single-axis bounds by telescoping one coordinate at a time.

**Prior work and scope.** [Tanner, Migdal and Jones](https://www.graphicon.ru/oldgr/library/siggraph/98/papers/tanner/tanner.pdf) incrementally update a moving texture cache. [Chang and Messerschmitt](https://people.eecs.berkeley.edu/~messer/PAPERS/Jan95.pdf) translate overlapping transform blocks, and [Yin et al.](https://www.merl.com/publications/docs/TR2002-47.pdf) analyze drift from downsampling and motion compensation. [Optimal recovery](https://arxiv.org/abs/2004.00195) studies worst-case estimation given partial information. See also the scroll and sparse-update references in Section 7.18. The comparison measures the correspondence query count and the spatial and temporal errors of the shared strip reconstruction.

### 7.22 Panning costs and motion probes

**Native Metal.** We recorded 16-frame triangular trajectories through nine resident 3840×2160 frames, moving one pixel horizontally or three vertically on each step. Anchors are rebuilt on both turns, every eighth frame, inside timing. The [native implementation](native/metal/pan.metal) uses exact 8×8 sums. A stronger exact control stores every 1×32 column or 32×1 row in the direction required for the run. At 4K it uses 2,058,240 bytes versus 1,029,120 for 8×8 history, excluding common resources. Both read current pixels for newly exposed, partial and clamped tiles. A different width map is applied on each of four repeating phases.

| M3 · 4K | Horizontal prepare / full ms | Vertical prepare / full ms | Peak error H / V | Peak change in error H / V |
|---|---:|---:|---:|---:|
| Fresh dense bilinear | 0.411 / 0.947 | 0.468 / 0.957 | 1 / 1 | 2 / 2 |
| Fresh sparse minimax | 0.126 / 0.676 | 0.130 / 0.670 | 4 / 4 | 3 / 5 |
| Exact lines | 0.093 / 0.608 | 0.097 / 0.664 | 0 / 0 | 0 / 0 |
| Nearest alignment | 0.099 / 0.651 | 0.098 / 0.602 | 8 / 8 | 14 / 10 |
| Linear | 0.096 / 0.640 | 0.097 / 0.648 | 2 / 2 | 2 / 2 |
| Conditional midpoint | 0.100 / 0.640 | 0.101 / 0.659 | 2 / 2 | 2 / 2 |

Each entry is the median of three process medians. Eleven shuffled batches of 32 frames follow two warm-ups. Preparation includes five levels. Full includes the final draw, excluding source rendering, CPU submission, readback and display. We compare every channel to fresh integer reduction. A change in error is the difference of two successive signed errors at the same screen coordinate. It measures disagreement with the moving reference, including effects of a changing width map. It is distinct from tracking one object in Section 7.14.

Midpoint used a median **34.6% less full-output GPU time than fresh dense** across six within-launch comparisons, with savings from 30.6% to 38.0%. Against sparse minimax the median was 4.0%, ranging from 0.9% to 11.7%. Several history methods were close in speed. Exact lines matched every tested byte and won the horizontal median. Linear had lower mean absolute RGB error than midpoint on both trajectories, 0.101 versus 0.124 horizontally and 0.019 versus 0.056 vertically. The substantial speed difference comes from reuse. The reason to consider midpoint is conditional worst-case control at half the exact line history, with similar throughput. Retain exact lines if memory and motion constraints allow. [Raw timings](benchmarks/results/scale) · [Independent summary](benchmarks/scale/pan_report.py).

**Flutter.** The [package](lib/src/hyperblur_pan.dart) retains the first dense reduction and refreshes exposed edges, partial cells and guards. Interpolated frames always refer to an exact alignment. The valid intersection shrinks if a scroll reverses before the next alignment. A resize, exhausted tolerance or unsupported interpolation triggers a full pass. Independent edits require invalidation by the caller. Flutter stores quantized images, so its numbers need separate measurement.

The live app generates a full-size skyline translated by known pixel steps behind 100 morphing droplets. The display image and the filter share that same source. Each measured run discards 24 warm-up samples, then records 132 Flutter frame timings. We shuffle three rounds of methods and scenes. Median raster milliseconds and application cadence are reported separately. The engine comparator uses Flutter image filters on the same fresh dense grid. The skyline shader, glass, clipping and compositor remain part of the workload. No blur-off subtraction is used because scheduling can shift time between stages.

| Current first-pass implementation | Fresh dense | Flutter grid | Nearest | Linear | Midpoint | App fps fresh / midpoint |
|---|---:|---:|---:|---:|---:|---:|
| Mac M3 3840×2160 · horizontal | 2.066 | 2.161 | 1.603 | 1.636 | 1.627 | 60.0 / 60.0 |
| Mac M3 · vertical | 1.806 | 2.284 | 1.631 | 1.637 | 1.637 | 60.0 / 60.0 |
| Pixel 9 Pro 2142×960 · horizontal | 2.461 | 2.476 | 2.473 | 2.440 | 2.400 | 120.0 / 120.1 |
| Pixel 9 Pro · vertical | 2.463 | 2.461 | 2.439 | 2.419 | 2.451 | 120.1 / 120.1 |
| Galaxy A14 5G 2343×1080 · horizontal | 11.059 | 9.424 | 8.602 | 9.007 | 10.027 | 40.8 / 39.7 |
| Galaxy A14 5G · vertical | 12.573 | 9.402 | 8.913 | 8.964 | 13.158 | 38.0 / 36.9 |

These are macOS profile and physical Android release sessions. Both motion directions reverse every 48 builds. The interpolation tolerance is eight additional ideal codes. The Mac result is sensitive to implementation. In the earlier second-pass session the horizontal midpoint took 8.293 ms versus 1.971 fresh. In the updated first pass it uses just the two adjacent retained texels and lets the next box reduction cancel the shared transfers. The analogous linear version uses hardware filtering. Even in the updated horizontal run, individual Mac fresh medians varied from 1.322 to 2.264 ms. On the Galaxy the blur-off cadence changed from 54.6 to 47.2 between two horizontal sessions. Do not pool devices or compare speeds across sessions as if paired.

A separate Mac repeat gave 1.053 ms for midpoint versus 1.269 ms fresh horizontally, and 1.090 versus 1.237 ms vertically. Linear took 1.053 and 1.069 ms. All reached 60 Flutter frames/s. Horizontal midpoint savings against fresh were approximately 21% and 17% in the two sessions, while absolute costs varied considerably. The ten sessions together contain 54,648 measured frames including the comparison methods.

An earlier control gave Flutter's engine the nearest-alignment cache. At one horizontal pixel per step the Mac's engine time rose from 2.063 to 9.570 ms. The Pixel remained near 2.4 ms. Galaxy cadence fell from 47.0 to 42.0 frames/s. At eight pixels the retained aligned tiles were exact on the test images. A diagonal step of (3,2) in nearest mode exceeded tolerance and refreshed on every measured frame. This control applies to nearest alignment. The later midpoint tests do not isolate the engine with an identical interpolated grid.

**Differences in motion.** Separate untimed readbacks cover 16 frames per pattern, forward and back. The following entries give the maximum across the entire five-level atlas on each device, ordered Mac / Pixel / Galaxy, for the updated first pass. The temporal column measures change in signed error. The other columns measure absolute error. Both use the refresh on the same frame as reference.

| Method | Horizontal bars test, temporal | Narrow strips, absolute | Gradient, absolute |
|---|---:|---:|---:|
| Nearest | 14 / 14 / 14 | 8 / 8 / 8 | 4 / 4 / 4 |
| Linear | 0 / 1 / 1 | 4 / 4 / 4 | 1 / 3 / 1 |
| Conditional midpoint | 1 / 3 / 1 | 2 / 2 / 2 | 2 / 3 / 2 |
| Fresh sparse minimax | 2 / 5 / 2 | 0 / 0 / 0 | 1 / 3 / 1 |

The stripe probe combines wide alternating vertical bands and thin horizontal lines. The narrow-strip probe places a one-pixel line every 32 pixels and reverses its polarity halfway across the screen. Sparse minimax was exact there because the pattern happened to favor it. The midpoint halved the largest error relative to linear on this constructed probe, while linear was usually better on the ramp. These tests do not establish a perceptual preference. [Live records](benchmarks/results/focus) · [Session checks](benchmarks/focus/pan_report.py) · [Interactive tables](https://rahiche.github.io/hyperblur/benchmarks.html#transport) · [Timestamped recordings](https://rahiche.github.io/hyperblur/demos.html?clip=skyline-midpoint).

### 7.23 What limits a live mobile frame?

The Metal timings in §7.22 end at GPU output. A Flutter application also builds the scene, shades the source, records commands, moves images between passes, draws glass and waits for presentation opportunities. Fewer mathematical reads need not shorten that chain. We ran a [component study](benchmarks/focus/main.dart) on both physical Android models with a full-size panning skyline, 100 moving droplets, 24 warm-up frames and 100 measured frames per condition, three rounds in shuffled order. The pan reverses every 48 builds. The following are medians of round medians, in milliseconds, except for app rate computed from vsync gaps.

| Skyline generated per frame | Shape construction | Flutter raster | App frames/s |
|---|---:|---:|---:|
| Pixel 9 Pro · dense + paths | 0.822 | 2.468 | 120.0 |
| Pixel 9 Pro · dense + analytic glass | 0.127 | 1.249 | 120.0 |
| Pixel 9 Pro · Flutter grid + analytic glass | 0.098 | 1.087 | 120.1 |
| Pixel 9 Pro · analytic glass without blur | 0.070 | 1.122 | 120.1 |
| Galaxy A14 5G · dense + paths | 2.364 | 8.620 | 47.9 |
| Galaxy A14 5G · dense + analytic glass | 0.215 | 6.353 | 53.3 |
| Galaxy A14 5G · Flutter grid + analytic glass | 0.215 | 5.919 | 52.3 |
| Galaxy A14 5G · analytic glass without blur | 0.254 | 8.552 | 57.6 |

Shape timing is a Dart stopwatch interval including frame bookkeeping. The analytic version evaluates a Cassini boundary and glints in a fragment shader instead of constructing and clipping paths. The two appearances differ slightly. Holding that renderer fixed isolates subsequent comparisons. On the A14 even eliminating the filter entirely did little for this procedural scene. Sampling a pre-rendered full-size document at the same moving viewport raised dense analytic glass to 90.1 app frames/s. Some conditions including clear clustered near 60 in this exploratory run, so we avoid drawing precise speed ratios from it. The [Pixel](benchmarks/results/focus/pixel-breakdown.json) and [Galaxy](benchmarks/results/focus/galaxy-breakdown.json) files include full-document variants with different tile phase and border semantics. The following transition test requests the fastest same-resolution mode and checks the reported rate between conditions.

### 7.24 How many values must a moving blend retain?

Suppose two fixed, opaque SDR layers $A,B$ fill the screen. A reveal, crossfade or ripple is specified by opacity at vertices spaced 32 pixels apart. The application knows the layers and the mask. It draws the blend at every physical pixel. Can it also obtain the blur without first writing and reading back a viewport-sized texture?

**Target and construction.** The target here is the exact mean of the composite in each 32×32 cell, followed by the same wide filter as the dense atlas. Work in one encoded color channel, in units of 0–255. At each pixel center $(u,v)=((i+1/2)/32,(j+1/2)/32)$ let $\phi$ denote the four products of the two horizontal and vertical linear interpolation weights. Write $m_k\in[0,1]$ for the four opacity vertices. Brackets denote a cell average. Before any mask is known, retain

$$
M=\langle(A+B)/2\rangle,\qquad D_k=\langle\phi_k(B-A)\rangle,\quad k=1,\dots,4.
$$

The desired mean is exactly $M+\sum_k(m_k-1/2)D_k$. This follows by distributing the sum and using $\sum_k\phi_k=1$. A constant mask needs only the two layer means. A spatially varying mask can correlate with the contrast inside a cell. Blending averages at the center discards that correlation.

**Lower bound including wide filtering.** Fix any finite convex combination of complete interior cell means, even a very wide one. Each cell may use its own continuous encoder of the two local real-valued layers into at most four real numbers, independently of the mask and of other cells. A decoder may be arbitrary and see all summaries and all mask vertices. Without access to additional source information its worst absolute error is at least **7.5 codes**. Thus five continuous scalar coordinates per cell are sufficient for exact evaluation and a uniform cap of four cannot guarantee error below 7.5. This also applies if the four coordinates are subsequently quantized. It is a bound on the maximum allowed per cell, with no claim about average variable-rate storage.

*Proof.* In each cell independently, take five parameters $(t,q_1,\ldots,q_4)$ on $|t|+\|q\|_\infty=1$. With $c=255/2$, fill quadrant $j$ with $A=c(1+t-q_j)$ and $B=c(1+t+q_j)$. Both are in range. The parameter surface is an antipodally symmetric copy of the four-sphere by radial normalization. By the [Borsuk–Ulam theorem](https://mtaylor.web.unc.edu/wp-content/uploads/sites/16915/2021/11/borsuk.pdf), the encoder has an antipodal collision. Choose one such pair per cell. For linear summaries a null vector of the five-parameter restriction suffices.

Write $r_k=2m_k-1$. Averaging the basis functions on the four quadrants gives

$$
T=\begin{pmatrix}3/4&1/4\\1/4&3/4\end{pmatrix}^{\otimes 2}.
$$

Indeed, the average horizontal coordinate on the left half is $1/4$ and the right half gives $3/4$. The two colliding cells have means $c(1\pm d)$ with $d=t+q^TTr/4$. Give every vertex of the entire grid an independent fair sign, shared by neighboring cells. Each cell sees four independent signs. Conditioning on one sign at a time and using $ (|x+y|+|x-y|)/2\ge |y|$ gives

$$
\mathbb E |d|\ \ge\ \max\{|t|,\|Tq\|_\infty/4\}
\ \ge\ \max\{|t|,\|q\|_\infty/16\}\ \ge\ 1/17.
$$

Here the inverse of the one-dimensional matrix has first row $(3/2,-1/2)$ and reversed second row, so the largest absolute row sum of $T^{-1}$ is four. Linearity of expectation gives a single **continuous, shared-vertex bilinear mask** whose weighted sum of $|d|$ is at least $1/17$, even though adjacent cells are dependent. For that mask, select the brighter member of each collision for one scene and the darker member for the other. The summaries are identical. The two filtered answers differ by at least $2c/17$. One error is at least $c/17=7.5$. This constructs fixed scenes and one possible mask, which is sufficient for a worst-case bound. [Exact arithmetic checks](benchmarks/scale/blend_bound.py) verify the transfer matrix, constants, guard normalization and example identities.

**Joint RGB corollary.** Even allowing cross-channel coding, fourteen continuous real coordinates per cell cannot guarantee a worst-channel error below **2.5 codes** for arbitrary real RGB inputs. Take three independent copies of the five parameters above, now on the boundary defined by $\max_{s\in\{R,G,B\}}(|t_s|+\|q_s\|_\infty)=1$. This is an antipodally symmetric copy of the fourteen-sphere. Borsuk–Ulam supplies a collision in each cell. Assign each cell to a channel attaining its maximum. One channel gets at least a third of the total filter weight. For this fixed channel the same random shared mask argument gives expected weighted absolute deviation at least $1/51$ since all other cells contribute nonnegative absolute values. Choose the signs of the entire colliding RGB pairs to align that channel after fixing the mask. Half the resulting separation is at least $127.5/51=2.5$. Fifteen real coordinates suffice exactly by applying the construction independently to RGB. The upper and lower bounds here concern real information, independent of the byte encoding used by the shader.

**Scope and other methods.** Both results require continuous local encoding. They exclude joint coding across cells, discrete-only source domains, discontinuous bit packing, mask-specific setup, and decoders that can reread the originals. The real-arithmetic target precedes output rounding. They say nothing about the minimum number of GPU reads, perceptual thresholds, or a Gaussian approximation guarantee. Projecting a fixed integrand onto a changing basis has clear precedents in [precomputed radiance transfer](https://www.microsoft.com/en-us/research/publication/precomputed-radiance-transfer-real-time-rendering-dynamic-low-frequency-lighting-environments/) and [wavelet product integrals](https://graphics.stanford.edu/papers/allfreqmat/). The continuous-information argument belongs to the tradition of [nonlinear approximation widths](https://research.ibm.com/publications/optimal-nonlinear-approximation). The tests below measure how the shared mask constrains the result after positive spatial filtering.

**Implementation.** [HyperBlurBlend](lib/src/hyperblur_blend.dart) retains both source images for display. Setup processes rows then columns, producing five RGB texels per guarded cell. For each complete axis it doubles the weighted differences because each basis function has mean one half. For a partial or exterior axis it uses a factor of one and evaluates the weights at clamped source pixel centers in the nearest valid cell. Signed values map to the unit interval with zero at one half. On each update, [one shader](shaders/hyperblur_project.frag) samples the five values and four mask vertices, removes the scale, and hands the guarded grid to the existing separable filter. The [display shader](shaders/hyperblur_blend.frag) samples both original layers through the same mask at full resolution. No cross-frame recursion is involved. Changing either original requires new setup.

For complete cells, in an ideal UNORM8 pipeline rounding to nearest after each setup pass, $M$ incurs at most one code and each normalized signed contrast at most two codes. The four signed coefficients have total absolute weight at most $1/2$ after removing the two factors of two. Including one final grid rounding gives at most **2.5 codes** relative to the ideal composite mean before later filter passes. This calculation excludes texture-coordinate precision, arithmetic error, compression, edge cells and roundoff in the dense comparator. The measured Flutter errors below sometimes exceed it.

### 7.25 Transitions on four physical phones

The [live app](benchmarks/focus/blend.dart) renders a city and mountains independently at the exact viewport dimensions, once each. A radial wave changes the mask every frame. Both layers remain fixed. All rows below share 50 moving and merging pairs, analytic glass, five widths, lighting and scene timing. The dense methods render the blend into a full-size image for reuse by the display and reducer. **With copy** projects the same five moments but restores that intermediate for display. The other four paths draw the composite directly. Center blends two cell means at the centroid. Sixteen regions blends sixteen pairs of 8×8 means. Direct sparse blends the two layers at the minimax sample locations each frame. All three controls get the same opportunity to skip a full-size intermediate.

| Median app frames/s | A05s | A14 5G | Pixel 7 | Pixel 9 Pro | Mac M3 |
|---|---:|---:|---:|---:|---:|
| Flutter grid | 33.0 | 66.9 | 90.0 | 120.0 | 57.5 |
| Fresh dense | 33.7 | 68.6 | 90.1 | 120.0 | 59.6 |
| With copy | 37.3 | 65.5 | 90.0 | 120.0 | 60.0 |
| Center | 80.6 | 89.4 | 90.1 | 119.5 | 60.0 |
| Sixteen regions | 78.5 | 84.8 | 90.0 | 120.0 | 60.0 |
| Direct sparse | 70.5 | 81.6 | 90.0 | 119.1 | 60.0 |
| **Five moments** | **79.4** | **89.0** | **90.0** | **119.1** | **60.0** |
| Clear | 90.0 | 90.1 | 90.1 | 119.6 | 60.0 |

[Galaxy A05s](benchmarks/results/focus/a05s-confirm.json) 2400×1080, [A14 5G](benchmarks/results/focus/galaxy-confirm.json) 2343×1080, [Pixel 7](benchmarks/results/focus/pixel7-confirm.json) 2264×1080 and [Pixel 9 Pro](benchmarks/results/focus/pixel-confirm.json) 2142×960 used Flutter 3.47.5 release under Firebase Test Lab. Each method was measured for 240 frames after 24 warm-ups in each of five shuffled rounds. Android reported 90, 90, 90 and 120 Hz respectively, with thermal codes 0, 3, 0 and 2 throughout each session. The A14 logged Impeller OpenGL ES, the A05s logged Vulkan then OpenGL ES, and both Pixels logged Vulkan. The [Mac](benchmarks/results/focus/mac-confirm.json) used profile mode at 3840×2160, three rounds of 140 samples. On the Mac the path-based implementation remained competitive with much less raster time. All clips were recorded separately on macOS.

Five moments exceeded the matched Flutter grid in **every round on both Galaxies**. On the A05s the median of round rates was 2.40 times the Flutter grid rate. The fraction of gaps exceeding 1.5 refresh intervals fell from 100% to 13.4%, and the median round p95 frame span from 62.3 to 25.7 ms. The A14 went from 34.3% long gaps to 1.3%. With the full-size intermediate restored most of the gain disappeared. This intervention changes both the render target and pass scheduling. It cannot isolate memory bandwidth. The simple center method matched or slightly exceeded the new path's rate. Against sixteen regions the differences were about 1% and 5%. Those small margins do not establish a stable speed advantage. Both Pixels were near their display ceilings, with lower median raster time for Flutter grid. This is evidence for direct composition in a particular workload on two lower-end Android models.

An [independent A05s booking](benchmarks/results/focus/a05s-repeat.json) with the same APK, shuffle seed, 90 Hz mode and thermal status zero gave 78.2 versus 41.3 app frames/s, a ratio of 1.89. Projection led the matched Flutter grid in all five rounds. The first round was slower for most methods. All rounds are retained. The copy, center, sixteen-region and direct sparse controls reached 46.8, 78.8, 73.2 and 67.0 respectively. The p95 frame span fell from 49.0 to 26.2 ms and long gaps from 100% to 15.1%. Probe peaks agreed with the first booking. Setup took 194 ms. The bookings need not represent different physical handsets. Neither establishes sustained thermal or energy behavior.

An earlier [A14 session](benchmarks/results/focus/galaxy-blend.json) at thermal code 0 with three rounds of 180 frames measured 89.1 versus 68.1 for the same pair, 65.3 with the copy restored and 89.1 for center. With path-based clipping, projection ran at 65.0 versus 66.4 for Flutter grid. The [first Pixel session](benchmarks/results/focus/pixel-blend.json) reached 120 across methods. These controls limit the claim to the tested rendering architecture. Flutter's raster duration alone gave the wrong ranking on the A05s, 7.64 ms for projection versus 7.28 ms for Flutter grid. Vsync timestamps measure app frame opportunities, without proof of panel presentation, power savings or battery life.

**Setup matters.** Preparing five moments through the first small readback, including program loading and synchronization, took 213, 113, 27 and 94 ms respectively on those four phone runs. These individual observations exclude creating the two full-size images. They cannot be charged directly as pure GPU time or ignored in a one-off transition. Prepare the pair ahead of the animation. Rebuilding it every frame would defeat the design. No general live-camera, arbitrary backdrop or iPhone speedup follows.

**Output checks.** Separate calibration verifies the common downstream blur widths on a dense edge, with the engine setting adjusted as in §7.22. We also compare actual composite reductions and every channel in all five packed levels with a freshly blended dense image. A posed image test checks that the effect covers the glass. The figures below give the maximum absolute channel residual and maximum frame-to-frame change of residual across 32 sample times spaced 1/60 s apart. They concern the atlas, before the final tint and reflections. The fine test uses complementary four-pixel stripes within each eight-pixel region, mirrored in adjacent tiles so the linear mask slopes can alternate continuously. Every eight-pixel average is identical. At maximum slope, averaging loses 255/16 codes even in exact arithmetic.

| Method | A05s landscape | A14 landscape | Pixel 7 landscape | Pixel 9 Pro landscape | M3 landscape | A05s fine stripes |
|---|---:|---:|---:|---:|---:|---:|
| Center | 3 / 2 | 3 / 3 | 3 / 2 | 13 / 19 | 12 / 22 | 16 / 2 |
| Sixteen regions | 1 / 2 | 1 / 2 | 1 / 2 | 13 / 15 | 10 / 14 | 16 / 2 |
| Direct sparse | 4 / 2 | 4 / 2 | 4 / 2 | 14 / 16 | 12 / 16 | 1 / 2 |
| Five moments | 2 / 2 | 2 / 2 | 2 / 2 | 14 / 16 | 10 / 20 | 2 / 2 |

Across these two probes only projection held both maxima within two codes on the A05s, A14 and Pixel 7. This observation is retrospective. The sixteen-region control had lower mean landscape error on every device. Pixel 9 Pro and Mac showed larger peaks across methods. A Mac pilot also showed discrepancies between dense readbacks and independent arithmetic on the input bytes. We have not established a cause or a perceptual threshold. The measurements include additional random masks and wider bands. There is no observer study. Use the [three recordings](https://rahiche.github.io/hyperblur/demos.html?clip=blend-project) to assess appearance, with the distinct-frame counts shown for each resolution.

### 7.26 Native Android transition timing

A second [Kotlin/OpenGL ES harness](benchmarks/ports/gles) reuses the package shaders and fitted weights. It generates the same two full-size landscapes. Its final shader draws a liquid pair in each of 50 screen cells with simplified lighting. The glass animation differs from Flutter. It advances by a fixed step per draw. These are **synchronized CPU wall times through GPU completion**, including driver and waits, excluding swap and presentation. We use separate preparation and full trials, 16 warm-up and 84 measured frames, five shuffled rounds, and the median of round medians. The first launch attempt failed before a view was attached and produced no timings. Below are all three completed sessions with the corrected harness.

| Preparation / full draw, ms | A05s · Adreno 610 | A14 · Mali-G57 MC2 | Pixel 9 Pro · Mali-G715 |
|---|---:|---:|---:|
| Dense | 12.845 / 20.515 | 8.838 / 15.225 | 3.337 / 7.362 |
| Sparse after copy | 10.204 / 17.907 | 7.057 / 13.450 | 2.873 / 7.354 |
| Five moments with copy | 9.411 / 17.171 | 6.572 / 13.020 | 2.622 / 7.406 |
| Center | 2.572 / 15.020 | 2.446 / 10.386 | 2.186 / 7.367 |
| Sixteen regions | 3.087 / 15.318 | 2.654 / 10.577 | 2.212 / 7.404 |
| Direct sparse | 5.016 / 15.892 | 3.658 / 11.211 | 2.523 / 7.375 |
| **Five moments** | **2.299 / 15.017** | **2.414 / 10.596** | **2.035 / 7.371** |
| Clear | — / 13.774 | — / 9.540 | — / 7.306 |

Preparation includes making the mask and all five levels. Relative to fresh dense, five moments reduced that cost by 82%, 73% and 39%. The corresponding full draws saved **27%, 30% and approximately zero**. Simple center blending was essentially tied on the A05s and faster on the A14 for full draws. Relative to sixteen regions, five moments use five versus 32 RGB statistics per interior cell, a 6.4-fold reduction in that part of persistent storage. The two full-size inputs dominate total memory. Native one-time setup including first use took 85.3, 16.4 and 5.6 ms for projection, versus 14.5, 5.8 and 2.0 ms to prepare the simpler means. Short animations can lose the benefit.

All three sessions reported thermal status zero. Untimed RGB readbacks from the default framebuffer at two poses differed from dense by at most two codes with projection. Turning blur off changed some channels by over 190 codes. Across twelve five-level readbacks including four binary masks the peak was four for projection and one for sixteen regions. These native comparisons and the earlier Flutter results use distinct render paths. Flutter's [Impeller render-target code](https://github.com/flutter/flutter/blob/6a19cca56475dbfba1478ee68d7bd0c2ef891da1/engine/src/flutter/impeller/renderer/render_target.cc#L439-L453) can request lossy compression. Its actual use and role in the larger differences remain unverified. [A05s data](benchmarks/results/focus/a05s-gles.json) · [A14 data](benchmarks/results/focus/galaxy-gles.json) · [Pixel data](benchmarks/results/focus/pixel-gles.json)

### 7.27 A changing feed as an ordered set of rows

Consider an opaque stack of full-width images of arbitrary positive integer heights. The display can crop the first and last item at any physical pixel, insert, replace or reorder items and change every pixel of every item. There is no correspondence across frames. The input contract is narrower than arbitrary scene compositing. The application must have the images separately at display scale and know their placement.

**Reusing unchanged items.** For each item, keep the 32-pixel horizontal box mean for every scanline, including two clamped guard columns on each side. Copy just these narrow profiles into visible order at their actual vertical offsets. Then compute 32-row vertical means with clamping to the *visible* viewport. This commutes with stacking in real arithmetic because stacking selects an entire scanline from one item. Taking vertical means inside each card before cropping would lose the identities of the rows on a cut. The [implementation](lib/src/hyperblur_stream.dart) recomputes a profile when an item changes. Each retained item of width $W$ and height $H$ costs $(\lceil W/32\rceil+4)H$ additional texels. A 2400×1080 viewport of profiles takes 333 KiB in RGBA8 before allocation padding, plus any invisible parts of retained items.

**Conditional necessity.** Suppose a reusable item summary is the only information about that item's pixels available to a later grid builder. Require the exact first box of every integer crop, allowing a known black item below. In a complete horizontal bin let $r_i$ be the row means and extend them by zeros below the item. A crop beginning at $i$ reveals $32q_i=\sum_{j=0}^{31} r_{i+j}$. Starting at the last row, subtracting already recovered rows determines $r_i$. Thus the crop queries recover the entire vector of row means. For $B$ complete bins and height $H$, the independent values can vary over an open subset of $\mathbb R^{BH}$ by choosing constant row segments. A continuous real summary must have dimension at least $BH$ by invariance of domain. Equivalently, on a small sphere inside the cube a lower-dimensional continuous map must identify an antipodal pair. The profile attains that count for complete interior bins. This argument is for the prefilter grid with arbitrary crops. It leaves open cheaper approximations, direct image access and queries restricted to the final blurred image. Separable filters themselves are standard, as illustrated by [Halide's horizontal and vertical blur example](https://halide-lang.org/tutorials/tutorial_lesson_07_multi_stage_pipelines.html).

**Discarding history.** When the entire feed changes there is little reason to allocate a separate profile for every item. Instead draw each item's visible rows directly to its own interval of one narrow target. The first and last items cover the guard rows. Reduce the vertical axis once. This gives the same real-valued dense box on a different schedule. A sparse variant splits each 2×2 footprint into two 2×1 contributions. Each row belongs to exactly one item even when the footprint crosses a seam. Sampling phase is computed in viewport coordinates including the guard offset. This is important for a one-pixel item between two others. No texture array, maximum card count or previous frame is needed.

### 7.28 A symmetric sampler for arbitrary frames

Partition a 32×32 cell into 16×16 aligned 2×2 footprints. For row $j$ choose columns $x$ and $15-x$, each with weight $1/32$, where

$$x=(3\min(j,15-j)+p)\bmod 8,\quad p=(u\bmod 4)+4(v\bmod 2).$$

Here $(u,v)$ is the destination cell. The [shader](shaders/hyperblur_mirror.frag) takes 32 bilinear samples. The [strip implementation](shaders/hyperblur_strip.frag) takes two horizontal samples per original scanline. They have the same footprint weights in real arithmetic. Finite precision and the additional storage can change the output.

**Exactness and minimum count.** The two sites per paired row have mean column 7.5. In the first eight rows multiplication by three permutes residues modulo eight. Reflection gives two sites per column with mean row 7.5 as well. Thus for a table of footprint means the rule integrates any $a(j)+b(j)i+c(i)+d(i)j$ exactly, including arbitrary independent row ramps and column ramps. Conversely, exactness for row indicators requires positive total mass on all sixteen rows. Exactness for a linear ramp supported on one row requires its sample centroid to be 7.5. No individual aligned footprint has this coordinate. Therefore at least two sites per row are necessary in this fixed weighted-footprint model. This count does not cover general texture coordinates, other bases or adaptive estimators. One-dimensional stratification has extensive prior work, for example [Christensen, Kensler and Kilpatrick](https://research.pixar.com/docs/2018.Others.CKK.pdf). The restricted exactness and cost argument concerns the stated discrete rule.

**Counterexample.** Across each aligned 4×2 block of cells every site occurs once, so the mean over the block is correct for an identical repeated 32×32 tile. A larger pattern defeats the rule. Light exactly the 32 selected footprints in every cell and repeat the entire phase layout. Every interior estimate is white while the true mean is 1/8. After translating the pattern right two pixels, only two of the 32 lit footprints coincide with the sample set per cell. The estimate changes by 15/16 of full scale and every true mean stays at 1/8. Any constant-preserving subsequent filter leaves this interior flash intact. The [integer check](benchmarks/scale/stream_bound.py) includes the neighboring cell at each seam. Prefer dense reduction for unknown repetitive material.

### 7.29 Live feed results on physical Android phones

The [Flutter application](benchmarks/focus/feed.dart) creates native-size text, charts and rules on demand, scrolling nine physical pixels per produced frame. It edits a visible chart every 13 steps, changes card content and discards off-screen items. Two heavier conditions also replace one item or all visible items every frame. Every path pays for creating its source cards. A separate clock drives the same 100 liquid drops. Scroll speed in pixels per second therefore varies with cadence. We ran three shuffled rounds of each workload, with 24 warm-up and 108 measured frames each, on each of two app builds. The results are median Flutter frames/s. These frame intervals do not measure panel presentation, energy or GPU time.

**First session.** Fresh creates a full-size viewport texture, densely reduces and filters it. Flutter grid uses the same dense input with calibrated built-in residual filters. Rows + copy adds the full-size presentation copy back to the cached method. Regular draws a cheap evenly spaced 4×4 sample pattern per cell directly from card images. It can clamp near individual item seams.

| Phone and load | Flutter grid | Fresh | Rows + copy | Cached rows | Regular | Clear |
|---|---:|---:|---:|---:|---:|---:|
| A05s, occasional | 43.6 | 42.4 | 38.8 | 67.3 | 69.3 | 83.7 |
| A05s, one | 32.0 | 32.2 | 23.8 | 43.2 | 54.7 | 65.1 |
| A05s, all | 17.5 | 17.7 | 13.4 | 22.4 | 28.7 | 35.9 |
| A14, occasional | 67.0 | 68.9 | 69.4 | 83.1 | 81.7 | 88.5 |
| A14, one | 50.2 | 58.4 | 65.2 | 67.0 | 61.8 | 69.9 |
| A14, all | 41.9 | 44.0 | 42.9 | 45.9 | 47.5 | 57.4 |

The copy ablation and the regular control both implicate full-frame composition in the Galaxy gains. Switching to 32 sparse lookups **while keeping the copy** only changed the first A05s result from 42.4 to 46.3. The Pixel 7 and 9 Pro generally stayed near 90 and 120 respectively. On the A05s the median reported raster duration actually rose from 5.68 to 5.84 ms with cached rows at the lightest load. These counters do not explain all the waits affecting cadence.

**Second session.** Each row compares methods within the same build. Both strip variants work from the current item images alone.

| Phone and load | Fresh | Cached rows | Dense strips | Mirror strips | Regular | Clear |
|---|---:|---:|---:|---:|---:|---:|
| A05s, occasional | 42.1 | 67.8 | 60.9 | 66.9 | 69.8 | 83.0 |
| A05s, one | 31.9 | 46.5 | 49.4 | 52.3 | 54.4 | 65.5 |
| A05s, all | 17.7 | 22.6 | 27.8 | 28.1 | 28.6 | 35.5 |
| A14, occasional | 67.9 | 83.8 | 76.5 | 82.4 | 81.0 | 88.5 |
| A14, one | 56.4 | 65.2 | 68.4 | 68.9 | 61.4 | 69.9 |
| A14, all | 43.4 | 43.6 | 49.2 | 50.2 | 48.2 | 57.4 |

When **every card changed**, direct dense strips increased A05s throughput by 57% over fresh dense. The A14 gain was 13%. The regular control was slightly faster on A05s and slightly slower on A14. The mirror strip gains over dense strips were small in that case. A05s reached only 35.5 frames/s even with blur removed. Redrawing the cards and glass imposes a separate ceiling. The best measured schedule depends on how often items are replaced. For occasional edits, reuse row profiles. For frequent replacement, compare direct dense strips first. The two Galaxy sessions independently reproduce the cached benefit during ordinary scrolling.

The [quality probes](benchmarks/focus/feed_report.py) check all five levels including guard cells at 16 positions with a chart changing every frame, as well as width calibration and a separate on-screen mask check. The maximum absolute RGB differences between cached and fresh levels were 1, 1, 1 and 10 codes on A05s, A14, Pixel 7 and Pixel 9 Pro respectively. In the same order the direct dense strip peaks were 1, 1, 1 and 9, and mirror strip peaks were 3, 3, 3 and 8. The corresponding regular-grid peaks were 21, 21, 36 and 14. The larger Pixel 9 Pro deviations make a one-code guarantee across backends untenable. These are samples from one scene, with no human threshold study. Three [recordings](https://rahiche.github.io/hyperblur/demos.html?clip=feed-rows) show the changing chart in a separate wall-clock run on macOS.

### 7.30 Each video frame starts from scratch

The [native Android test](benchmarks/ports/gles/README.md#decoded-video) decodes a 128-frame AVC sequence through MediaCodec on four phones. It reads a new external texture on every frame. Input consists of four unscaled 1920×1080 center crops of procedural motion clips, 32 frames each, joined by hard cuts. Some effects are baked into the originals. The Pixel 9 Pro displays the central 1920×960 pixels. The other three show the full frame. Every method displays its own full-resolution background and the same 100 drops. There is no temporal denoising, training, motion vector or foreknowledge of the next frame. This fixture exercises changing decoded pixels. It leaves natural camera footage, variable frame rate, HDR and sustained playback power open.

**Why fewer lookups can lose.** A 32×32 box can start with sixteen bilinear reads per 8×8 output, four per 4×4 output or one per 2×2 output. The initial pass covers the same 256 aligned footprints per cell. Each variant then finishes the box on intermediate RGB textures. For the sparse case we can also assign 16 or 32 bilinear reads to 16 fragments instead of one. That changes the per-fragment work, intermediate memory and rounding. The [external image specification](https://registry.khronos.org/OpenGL/extensions/OES/OES_EGL_image_external.txt) allows conversion during texture sampling. The timings isolate a scheduling effect. They do not identify a specific hardware mechanism such as register pressure, texture conversion cost or bandwidth saturation.

**Endpoint.** Values below are synchronized milliseconds for **preparation / full draw** from independent runs. Preparation includes any copy, reduction, filtering and storage of all five blur levels. The full draw adds the background and visible glass. Both start after texture acquisition and include host submission through GPU completion. The unpaced acquisition and swap throughput test is separate. Each of three rounds shuffles methods and endpoints, discards 16 warm-up frames and retains 112. Values are medians of three run medians. The first A14 session reported [Android thermal status 3](https://developer.android.com/reference/android/os/PowerManager#THERMAL_STATUS_SEVERE) throughout. Its repeat and the other rows reported zero.

| Device, session | RGB copy + dense | Dense 16 reads | Dense 4 reads | Dense 1 read | Split mirror 32 | Split minimax 16 |
|---|---:|---:|---:|---:|---:|---:|
| A14, hot | 5.90 / 8.70 | 12.65 / 15.31 | 3.58 / 7.19 | 3.69 / 7.08 | 4.40 / 7.46 | 3.47 / 6.62 |
| A14, repeat | 5.89 / 8.58 | 15.69 / 16.59 | 3.38 / 7.28 | 3.46 / 6.95 | 4.04 / 7.17 | 3.30 / 7.21 |
| A05s, first | 10.23 / 17.96 | 5.07 / 13.51 | 5.06 / 13.65 | 5.29 / 13.57 | 3.74 / 12.13 | 3.43 / 11.90 |
| A05s, repeat | 7.89 / 13.44 | 5.58 / 11.37 | 4.85 / 12.58 | 4.29 / 11.39 | 3.70 / 10.17 | 3.52 / 9.92 |
| Pixel 7 | 3.92 / 5.30 | 6.98 / 7.85 | 3.41 / 5.31 | 2.79 / 5.41 | 2.83 / 5.51 | 2.70 / 5.43 |
| Pixel 9 Pro | 3.32 / 3.76 | 4.48 / 5.44 | 3.02 / 3.47 | 2.89 / 3.40 | 2.95 / 3.52 | 2.90 / 3.41 |

The A14 repeat shows the largest shift. The one-read dense first pass reduced synchronized full drawing by 58% against direct 16-read dense and by 19% against the existing RGB-copy dense control. Unpaced rates were 90.1, 68.6 and 90.1 frames/s respectively. On Pixel 7, the gain in dense preparation from 6.98 to 2.79 ms essentially vanished in the full draw against the copy control. On A05s the split mirror saved about 10% relative to the fastest dense full draw in each session. Split minimax was a little faster still. The cheaper regular split grid took 11.60 and 10.25 ms on A05s. Its peak stored error was 17 codes versus 4 for split mirror and 6 for split minimax. No single schedule wins everywhere.

**Timing and quality limits.** The app checks timestamps at decoder output and texture latch and processes all frames, even when a method is slow. Throughput includes acquiring frames, buffer swaps and pacing. It is processing capacity for a 30 fps source. For example, the A05s RGB-copy dense control ranged from 89.9 to 72.3 frames/s across sessions. Asynchronous overlap and device state matter. We cannot infer an exact blur duration by subtracting clear timings. The [interactive results](https://rahiche.github.io/hyperblur/benchmarks.html#stream) include the exploratory sessions. The [validator](benchmarks/ports/gles/video/report.py) checks all measured timestamps, 48 five-level readbacks and four full-screen comparisons per session. Across the six isolated-cost sessions, the split mirror differed from the RGB-copy dense reference by at most four codes on the stored levels and two on the sampled screens. Its peak adjacent-frame change in signed error was six codes. The adversarial example in §7.28 precludes extending these numbers to all videos.

### 7.31 What an RGB copy costs on Apple silicon

The [Metal video probe](benchmarks/ports/metal_video) uses the same 128-frame AVC input as §7.30. AVAssetReader supplies 1920×1080 luma and half-resolution chroma in two planes. We compare converting each full frame to a separate RGB8 texture with reducing the decoder planes directly. One control pairs luma and chroma at every 2×2 footprint. A second averages each plane on its own grid and applies the affine color conversion once per cell. Clipping, edge handling and RGB rounding can change the answer. All blurred variants build the same five levels and draw the same moving glass over the full-size decoded source.

Two [Apple M3 sessions](benchmarks/results/metal-video) measured GPU command buffers after frame acquisition. Each entry is the median of three round medians, with 112 measured frames per round. Times in microseconds cover **preparation / full scene** in separate dispatches. The full scene includes preparation and a complete offscreen draw. These times exclude decoding and display presentation. They do not predict iPhone speed.

| Reduction | M3 run 1 | M3 run 2 | Atlas MAE | Peak change in error | Screen peak |
|---|---:|---:|---:|---:|---:|
| Clear, rims only | — / 216 | — / 216 | — | — | — |
| RGB8 copy then dense | 281 / 491 | 275 / 463 | reference | 0 | 0 |
| Paired dense | 63 / 281 | 59 / 279 | 0.051 | 2 | 1 |
| Separate dense planes | 62 / 281 | 61 / 279 | 0.058 | 2 | 1 |
| Regular 16-site lattice | 36 / 255 | 34 / 254 | 0.588 | 23 | 8 |
| Minimax 16, one thread per cell | 57 / 273 | 55 / 268 | 0.094 | 7 | 2 |
| Mirrored 32, one thread per cell | 61 / 279 | 58 / 276 | 0.076 | 6 | 2 |

Errors are RGB levels out of 255 versus the staged RGB8 path. The fourth decode checks every guarded atlas cell at every frame, including the change in signed residual across the three cuts. Screen peaks cover the first and last frame of each shot. The direct dense paths saved 40–43% of full-scene GPU time against staging and essentially tied each other. The regular lattice was fastest. The irregular 16-site pattern reduced its peak change in error from 23 to 7 while taking 5–7% longer for the full scene. This supports avoiding a full-size intermediate when a decoder exposes its planes. It provides little evidence for a unique speed advantage of the sampling pattern.

### 7.32 Decoded video on physical iPhones

The [same native Metal test](benchmarks/ports/metal_video) ran twice per phone model in Firebase Test Lab. The iPhone 16 Pro reported an A18 Pro GPU and iOS 18.3.2. The third-generation iPhone SE reported an A15 GPU and iOS 26.3.1. Each [session](benchmarks/results/metal-video) starts a new test and can use a different physical unit. Every sampled thermal state was nominal. Recording was disabled.

Both devices render a complete 1920×1080 offscreen scene even though the SE has a smaller screen. The table reports **preparation / full scene** in GPU milliseconds. Each is a median of three round medians from independent command buffers. The preparation measurement includes any RGB copy, reduction and all five blur levels. The full measurement repeats preparation and draws the moving glass over the video. Neither interval includes video decoding, CPU submission or display presentation.

| Phone, session | RGB8 copy + dense | Dense planes | Paired dense | Minimax 16 | Regular grid | Clear scene |
|---|---:|---:|---:|---:|---:|---:|
| 16 Pro A | 0.937 / 1.597 | 0.182 / 0.815 | 0.187 / 0.813 | 0.171 / 0.784 | 0.098 / 0.759 | 0.653 |
| 16 Pro B | 0.934 / 1.568 | 0.164 / 0.809 | 0.165 / 0.812 | 0.141 / 0.782 | 0.094 / 0.742 | 0.641 |
| SE A | 0.972 / 2.181 | 0.219 / 1.508 | 0.234 / 1.522 | 0.179 / 1.467 | 0.143 / 1.431 | 1.278 |
| SE B | 0.971 / 2.184 | 0.221 / 1.509 | 0.236 / 1.524 | 0.181 / 1.468 | 0.146 / 1.433 | 1.277 |

**The largest saving comes from avoiding full-frame RGB staging.** Separate dense planes beat RGB8 staging in all 12 paired round medians. Full-scene GPU time fell 48–49% on the 16 Pro and 31% on the SE. The paired dense control also avoids staging and finished within 1.1% of the separate-plane method in each session. An application already using this control has little to gain from changing the order of color conversion alone.

The [budget view](https://rahiche.github.io/hyperblur/benchmarks.html#stream) divides GPU duration by a reference display period. At 120 Hz, 16 Pro preparation took 1.96–2.19% of the 8.33 ms budget with dense planes and about 11.2% with staging. At 60 Hz the SE used 1.32–1.33% and 5.83% respectively. The clear control keeps the background and moving rims. Its time is an independent observation. Subtracting it does not isolate blur cost.

The regular grid in the table uses one SIMD group per cell. In all four sessions its peak change in signed atlas error was 22 RGB levels, compared with 7 for minimax and 2 for the dense plane methods. Peak differences from RGB8 staging across the eight checked full renders were 8, 2 and 1 respectively. Minimax took 2–5% longer than that regular grid for the complete scene. These are tradeoffs on a short procedural reel. A live camera, HDR content, sustained energy use and human visibility thresholds remain open.

### 7.33 Live scrolling on physical iPhones

The [Flutter feed from §7.29](benchmarks/focus/README.md#physical-iphone-runs) ran at 2622×1206 on the 16 Pro and 1334×750 on the third-generation SE. The two builds share eight methods and each adds two controls. Each build ran three shuffled rounds of ten methods at three update rates. After 24 warm-up frames per trial, the app recorded 108 frame timings, or 38,880 in total. The [raw sessions](benchmarks/results/focus) passed width, mask, dimension and timing checks. All sampled thermal states were nominal.

**Both phones ran near their respective refresh ceilings.** The three methods below produced about 120 Flutter frames/s on the 16 Pro and 60 on the SE. These are app intervals. We did not measure display presentation. Each entry gives **median raster time / median frame span** in milliseconds, aggregated as the median of three round medians. Span runs from vsync to raster finish. It includes other work and waits. Neither measure isolates the GPU cost of blur.

| Phone | Build | Cards changing | Cached rows | Fresh dense | Flutter grid |
|---|---|---|---:|---:|---:|
| 16 Pro | Cache and copy | Occasional | 0.67 / 2.51 | 0.96 / 2.73 | 1.02 / 3.39 |
| 16 Pro | Direct strips | Occasional | 0.72 / 2.70 | 0.98 / 2.93 | 1.06 / 3.56 |
| 16 Pro | Cache and copy | One every frame | 0.68 / 3.21 | 0.87 / 3.31 | 0.89 / 4.02 |
| 16 Pro | Direct strips | One every frame | 0.73 / 3.41 | 0.98 / 3.53 | 0.99 / 4.30 |
| 16 Pro | Cache and copy | All every frame | 0.96 / 4.12 | 0.51 / 3.24 | 0.16 / 1.75 |
| 16 Pro | Direct strips | All every frame | 0.78 / 4.12 | 0.28 / 2.08 | 0.16 / 1.82 |
| SE | Cache and copy | Occasional | 1.26 / 3.88 | 1.23 / 4.03 | 1.10 / 5.14 |
| SE | Direct strips | Occasional | 1.29 / 3.86 | 1.26 / 4.03 | 1.11 / 5.10 |
| SE | Cache and copy | One every frame | 1.02 / 5.71 | 0.93 / 5.34 | 0.74 / 5.67 |
| SE | Direct strips | One every frame | 1.04 / 5.68 | 0.94 / 5.38 | 0.74 / 5.62 |
| SE | Cache and copy | All every frame | 0.71 / 5.73 | 0.70 / 5.26 | 0.60 / 5.59 |
| SE | Direct strips | All every frame | 0.70 / 5.67 | 0.69 / 5.33 | 0.61 / 5.67 |

**The benefit depends on how much of the feed survives.** With occasional edits, cached rows reduced 16 Pro raster duration by 32–34% against the calibrated Flutter grid in the two builds. The saving of about 0.34 ms corresponds to four percent of an 8.33 ms reference period. Frame span fell by about a quarter. On the SE, frame span also fell by about a quarter but raster duration rose by 0.16–0.18 ms. A single timing counter would give a misleading picture of the SE result.

Regenerating every card invalidates the row cache. Flutter grid recorded the lowest median raster time of these three methods in all four such cases. Its 16 Pro raster duration even fell below the clear control. The data do not establish why. A change in app scheduling or device clocks could affect the measurements. We cannot infer a proportional GPU saving from them. The [interactive comparison](https://rahiche.github.io/hyperblur/benchmarks.html#stream) includes the individual rounds, p95 values and the other controls.

Across 16 positions with an animated chart, cached and direct dense strips each differed from fresh dense levels by at most one RGB code on the 16 Pro and two on the SE. The regular sparse grid reached 21 and 22 respectively. These probes check the stored levels separately from the moving scene. Neither visual preference nor a universal error limit follows from these examples.

### 7.34 How much time goes into drawing the glass?

The low cost of preparing five levels on the phones (§7.32) motivated a separate [composition experiment](benchmarks/ports/metal_video/README.md#full-scene-composition-controls). It uses the same decoded 1080p frames, filter weights and moving pairs. Each command buffer prepares its own blur from scratch and writes the full scene. The output texture supports rendering as well as compute writes for all controls. Each build randomizes the order of fourteen methods on each frame. We compare within each [session](benchmarks/results/metal-video). The extra target capability, different mix of methods and device clocks can change costs relative to §7.32.

Each of the 50 cells contains an animated droplet pair. In cell coordinates its center moves by at most 0.075 per axis. Every pixel that can receive blur or a rim must lie inside a rectangle of half-width 0.32 and half-height 0.20 relative to the moving center. Thus the union over time fits within half-extents (0.395, 0.275) of the fixed cell center. **Skip pose** rounds these limits outward to (0.396, 0.276). Outside this rectangle the kernel decodes and writes the video pixel immediately. No input detail, prior frame, motion vector or change detector enters that decision. It eliminates pose calculations over approximately 56% of the area in the continuous model. It does not skip any part of the dense blur.

The first five columns use the same dense reduction. **Original** uses the existing compute draw. **Triangle** recalculates the pose per fragment in a fullscreen render pass. **Cells** calculates the pose at each of four vertices per pair and shares it across fragments in that cell. **Specialized** is the compute draw with only the direct decoder path. **Skip pose** adds the test above to Specialized. The last two columns use the Cells draw with sparse input. Values are GPU milliseconds for the complete scene, aggregated as in §7.32.

| Session | Original | Triangle | Cells | Specialized | Skip pose | Cells, minimax 16 | Cells, regular grid |
|---|---:|---:|---:|---:|---:|---:|---:|
| 16 Pro A | 0.825 | 0.810 | 0.781 | 0.784 | 0.703 | 0.756 | 0.700 |
| 16 Pro B | 0.854 | 0.862 | 0.847 | 0.805 | 0.739 | 0.818 | 0.747 |
| SE A | 1.509 | 1.630 | 1.213 | 1.541 | 1.187 | 1.169 | 1.129 |
| SE B | 1.516 | 1.647 | 1.236 | 1.544 | 1.189 | 1.184 | 1.150 |
| M3 A | 0.239 | 0.254 | 0.290 | 0.231 | 0.236 | 0.293 | 0.263 |
| M3 B | 0.288 | 0.303 | 0.317 | 0.274 | 0.255 | 0.314 | 0.293 |

**The dense path gained time on both phones.** Relative to Original, Skip pose used 13.5–14.9% less full-scene GPU time on the 16 Pro and 21.3–21.6% less on the SE. It won 12 of 12 paired phone round medians, and 579 of 672 individual frame comparisons on the 16 Pro and 666 of 672 on the SE. These nearby frames are correlated and do not represent independent device replications. The incremental saving against Specialized was about 8–10% and 23% respectively. Against Cells it was 10.0–12.8% and 2.1–3.8%. The M3 result varied more. Skip pose took 2.1% longer than Specialized in one session and 7.0% less in the other.

The sparse regular grid with Cells was 3–5% cheaper than Skip pose on the SE. On the 16 Pro the two were within 1.2% in both sessions. The regular grid still had a peak change in stored error of 22 levels versus two for the dense path. Its speed therefore comes with a measurable tradeoff. The grid and alternative filters could also use the same early exit. We did not time those combinations.

Across all 128 frames of every session, each of the four alternative dense draws stayed within one RGBA code per channel of Original at every output pixel. The dedicated comparisons read back the images outside the timing runs. This is a measurement on one reel and animation. The sparse columns use different reductions and do not inherit that bound. They retain the earlier eight full-frame comparisons against the RGB8 reference.

The bound depends on the extent of the effect, independently of the changing background. Wider rims, refraction outside the clip or a different animation would need new extents. This is conventional spatial culling applied to an expensive draw. It can benefit other blur filters as well. These experiments establish neither a new blur algorithm nor a corresponding change in displayed app cadence.

### 7.35 Flutter when the whole feed changes

Where does the saving in §7.34 transfer to a Flutter app? The existing Flutter material already receives its pose once per pair. We instead restrict the area shaded by each pair and change how the app creates the background. Both changes are available in the [Flutter package](doc/USAGE.md#when-the-entire-background-changes-every-frame).

The [experiment](benchmarks/focus/README.md#live-glass-on-changing-frames) runs release builds on six physical phones in Firebase Test Lab. Each app draws 100 moving droplets with continuously varying blur widths from 48 to 104 source pixels using five stored levels. Scroll positions, content changes and replacements depend on the produced frame number. Time drives the glass motion separately. Every method pays for rendering the full-resolution source and drawing the result. No method uses previous-frame pixels or advance knowledge of the next image.

We ran two sessions per model with different treatment sets. In each, three randomized rounds include 24 warm-up frames followed by 108 measured frames per treatment. The two sessions together contribute 73,872 measured Flutter frames across the three workloads in §§7.35–7.36. We take the median of the three round statistics. App cadence uses Flutter vsync intervals. Frame span runs from vsync to raster finish. It includes scheduling and build work, and ends before display presentation. Neither counter isolates the GPU cost of blur. The 16 Pro reported thermal state 1 in 26 of 60 trials in session B. The sessions are short and do not establish sustained energy or thermal behavior.

**Feed.** All visible cards change every frame. Original dense first renders each card to an image and composites those images into a viewport. Dense strips uses the individual images directly. One image draws all card commands into a single full-size target. One + tight also restricts the material to the region computed below. Joined records the two filter directions in one snapshot. Flutter grid and Flutter + tight replace the residual filter with calibrated engine filters on the same dense grid, using the original and single-target compositions respectively. Sparse + tight changes the input sampling to the minimax pattern. Entries are app frames/s. A dash marks an unmeasured combination.

| Phone and session | Original dense | Flutter grid | Dense strips | One image | One + tight | Joined | Flutter + tight | Sparse + tight |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| A05s A | 17.67 | 17.87 | 28.16 | 33.79 | 34.15 | — | 34.64 | 36.20 |
| A05s B | 18.00 | 17.80 | — | — | 34.64 | 35.02 | 35.15 | 36.62 |
| A14 A | 44.23 | 43.63 | 50.22 | 57.39 | 59.89 | — | 59.15 | 61.03 |
| A14 B | 44.23 | 41.92 | — | — | 59.89 | 59.16 | 58.80 | 61.03 |
| Pixel 7 A | 90.26 | 90.30 | 90.27 | 90.28 | 90.28 | — | 90.27 | 90.27 |
| Pixel 7 B | 90.24 | 90.25 | — | — | 90.23 | 90.25 | 90.24 | 90.23 |
| Pixel 9 Pro A | 120.04 | 120.05 | 120.04 | 120.05 | 120.05 | — | 120.05 | 120.05 |
| Pixel 9 Pro B | 118.94 | 114.70 | — | — | 117.84 | 115.72 | 118.93 | 116.77 |
| 16 Pro A | 119.98 | 119.98 | 119.98 | 119.98 | 119.98 | — | 119.98 | 119.98 |
| 16 Pro B | 119.98 | 119.98 | — | — | 119.98 | 119.98 | 119.98 | 119.98 |
| SE A | 60.00 | 60.00 | 60.00 | 60.00 | 59.99 | — | 60.00 | 60.00 |
| SE B | 59.99 | 60.00 | — | — | 60.00 | 60.00 | 60.00 | 59.99 |

The largest difference was the cost of creating the source. In session A the A05s rose from 17.67 to 33.79 frames/s with one image and to 34.15 with the smaller drawing area. That last rate was 21% above direct dense strips. The A14 rose from 44.23 to 57.39 and then 59.89 frames/s. **The engine filter also benefited** from the same source and bounds, reaching 34.64 and 59.15 frames/s. The bulk of these savings is available with either filter. In B the A05s went from 18.00 to 34.64 frames/s and the A14 repeated 44.23 to 59.89. Flutter + tight reached 35.15 and 58.80 respectively.

The iPhones remained at their refresh limits. On this workload, One + tight actually increased median frame span relative to Original dense, from 3.43 to 4.15 ms on the 16 Pro in A and 3.39 to 4.26 ms in B. On the SE the corresponding values were 5.30 to 5.77 and 5.35 to 5.93 ms. The Pixel 9 Pro changed direction between sessions, from 7.98 to 7.00 ms in A and 8.53 to 9.95 ms in B. These measurements argue against a universal change to the default compositor.

**Bounds for the analytic glass.** In coordinates aligned to the pair, let $a$ be half the separation, $r$ the radius, $b^4=r^2(4a^2+r^2)$, $s=\sqrt{4a^2x^2+b^4}$ and $F=x^2+y^2+a^2-s$. The [shader](shaders/hyperblur_glass.frag) uses $g=\nabla F/2$ and a first-order distance estimate. For $B=\max(10^{-5},\min(b^2,b^4/(4a^2)))$, omitting the second term of the minimum at $a=0$,

$$
\lVert g\rVert^2=F+b^4/s-a^2b^4/s^2\le F+B.
$$

The first bound follows from $s\ge b^2$ and the second by maximizing $1/s-a^2/s^2$. Let $u$ be design units per source pixel and $d=1.8+0.6u$ the outer rim including antialiasing. A surviving exterior point satisfies $F\le 2d\sqrt{F+B}$ including the gradient floor. Therefore $F\le E=2d(d+\sqrt{d^2+B})$. Interior points also satisfy this inequality. Using $g_y=y$ and $x^2\le x^2+y^2$ gives

$$
y^2\le E+B,\qquad x^2+y^2\le a^2+E+\sqrt{b^4+4a^2E}.
$$

The [painter](lib/src/hyperblur_live.dart) rotates the enclosing rectangle, intersects its axis extents with the radial bound, adds one source pixel and applies the optional clip. This derivation is specific to this material. It leaves every source pixel available to the blur.

**Validation.** We checked apparent widths at eight settings within 10% of the target 10–90% spread and required mask intersection over union of at least 0.9. At five fixed poses on the feed, tight versus wide rectangles differed by at most nine RGB codes out of 255. Comparing the single target and tight painter together with the original dense path gave peak differences of 31–42, mean absolute error below 0.62 codes and fewer than 0.019% of channels differing by more than four in each session. This comparison includes changes in composition and clipping. It is a sampled check, with no error guarantee on other content.

The first combined-filter builds on both Galaxy models inverted the order of the five levels. We retained the [two rejected sessions](benchmarks/results/focus/rejected) as negative controls and reran them after removing an extra OpenGL ES inversion. In the accepted B sessions, the combined path matched the ordinary dense atlas at every RGB channel of all 16 feed probes per phone. The timing results give no consistent reason to enable it by default.

### 7.36 One new full-size image per frame

A video-like producer may already supply one full-size image. There are then no card images to eliminate. We generated a new landscape texture each frame with a scene cut every 45 steps. The package received the current Flutter image through `HyperBlurLiveFrame.fromImage`. The second test used a less expensive time-varying gradient, rectangles and fine lines. Both include source generation. Neither includes camera capture, hardware video decoding or a transfer from an external texture ID. For native decoder measurements see §§7.30–7.34.

Each entry gives **app frames/s / median frame span in ms**. Clear keeps the original analytic glass with blur disabled. Its material differs from the tight painter, so subtracting it would not isolate the filter. See the [interactive chart](https://rahiche.github.io/hyperblur/benchmarks.html#stream) for build and raster times, frame budget shares, long gaps and individual rounds.

**Landscapes and cuts**

| Phone and session | Original dense | Tight bounds | Joined | Flutter + tight | Sparse + tight | Clear |
|---|---:|---:|---:|---:|---:|---:|
| A05s A | 16.08 / 79.90 | 16.27 / 78.81 | — | 16.38 / 77.03 | 16.69 / 74.60 | 17.13 / 70.93 |
| A05s B | 16.16 / 79.47 | 16.27 / 79.24 | 16.35 / 78.08 | 16.38 / 78.12 | 16.72 / 74.56 | 17.17 / 71.99 |
| A14 A | 33.12 / 34.62 | 33.87 / 32.60 | — | 33.20 / 31.42 | 34.10 / 32.17 | 34.62 / 29.03 |
| A14 B | 33.10 / 35.19 | 33.86 / 31.97 | 33.79 / 34.01 | 33.49 / 30.44 | 34.12 / 33.44 | 34.54 / 29.87 |
| Pixel 7 A | 84.72 / 8.05 | 84.74 / 7.44 | — | 84.74 / 7.91 | 86.24 / 7.62 | 87.05 / 6.12 |
| Pixel 7 B | 84.69 / 8.03 | 84.71 / 7.58 | 85.45 / 7.73 | 84.70 / 8.31 | 85.44 / 4.93 | 86.98 / 7.51 |
| Pixel 9 Pro A | 116.78 / 4.60 | 116.78 / 4.33 | — | 116.77 / 4.42 | 118.94 / 4.10 | 118.93 / 3.95 |
| Pixel 9 Pro B | 116.78 / 6.96 | 115.72 / 6.71 | 117.84 / 6.31 | 116.79 / 7.15 | 118.95 / 6.10 | 118.95 / 5.90 |
| 16 Pro A | 119.98 / 2.57 | 119.98 / 2.64 | — | 119.98 / 2.99 | 119.98 / 2.63 | 119.98 / 2.33 |
| 16 Pro B | 119.98 / 2.66 | 119.98 / 2.58 | 119.98 / 2.62 | 119.98 / 2.96 | 119.98 / 2.63 | 119.98 / 2.29 |
| SE A | 60.00 / 3.88 | 60.00 / 3.87 | — | 60.00 / 5.23 | 60.00 / 3.57 | 60.00 / 3.03 |
| SE B | 60.00 / 3.85 | 60.00 / 3.91 | 60.00 / 3.74 | 60.00 / 5.20 | 60.00 / 3.61 | 60.00 / 2.99 |

On the 16 Pro, dense tight bounds took 2.64 and 2.58 ms against 2.99 and 2.96 ms with the matched engine filters. On the SE it took 3.87 and 3.91 ms against 5.23 and 5.20 ms. The differences of 12–13% and 25–26% were in frame span at equal app cadence. The older dense path was already close to these times. The smaller drawing area alone cannot explain this advantage. On the A05s and A14 even the unblurred control was slow in this workload. In A, removing the blur entirely still left the A05s at 17.13 frames/s and the A14 at 34.62 frames/s.

**Gradient and moving detail**

| Phone and session | Original dense | Tight bounds | Joined | Flutter + tight | Sparse + tight | Clear |
|---|---:|---:|---:|---:|---:|---:|
| A05s B | 45.42 / 41.59 | 45.42 / 39.47 | 48.88 / 36.30 | 46.97 / 37.63 | 49.38 / 36.21 | 62.94 / 27.04 |
| A14 B | 90.12 / 10.54 | 90.12 / 10.66 | 90.12 / 10.66 | 90.12 / 10.74 | 90.12 / 10.28 | 90.12 / 9.03 |
| Pixel 7 B | 90.26 / 7.79 | 90.23 / 7.89 | 90.24 / 7.38 | 90.23 / 7.77 | 90.24 / 7.70 | 90.24 / 6.68 |
| Pixel 9 Pro B | 120.04 / 6.62 | 120.04 / 6.66 | 118.96 / 6.13 | 120.06 / 7.20 | 118.93 / 6.01 | 118.94 / 5.26 |
| 16 Pro B | 119.98 / 2.70 | 119.98 / 2.50 | 119.98 / 2.59 | 119.98 / 3.31 | 119.98 / 2.56 | 119.98 / 2.13 |
| SE B | 60.00 / 4.06 | 60.00 / 4.10 | 60.00 / 3.88 | 60.00 / 5.36 | 60.00 / 3.78 | 60.00 / 3.06 |

On the A05s the joined and sparse paths reached 48.88 and 49.38 frames/s, compared with 45.42 for the standard dense version. The A14 was already near 90 with all methods. With this cheaper source, both iPhones again had shorter median spans for dense tight bounds than for Flutter + tight. On the Pixels, no method consistently won across the two workloads and both sessions. The sparse pattern can reduce some costs but can also lose fine moving detail (§7.15). We keep it opt-in. The full-image color checks in §7.35 concern the feed only.

### 7.37 The public Flutter widget

The live sessions above measure the package primitives in a custom renderer. We also tested [the widget itself](benchmarks/focus/widget.dart) in a separate release app. This time a notifier drove both the feed and the glass by step index. Each treatment ran three times with 24 warm-up and 108 measured frames. Measurements include creating all source content. All paths use the same default five-level dense pipeline. The frame IDs come from the glass paint callback, which also checks the dimensions of the source.

The first harness applied the device scale twice to the canvas path. Its output differed substantially from the direct image input, so we discarded that entire series. We corrected the transform and added a check on the [full output](benchmarks/focus/README.md#public-widget-on-physical-phones) at two fixed animation steps. The following values are **app frames/s / median frame span in ms** from the corrected series only.

| Phone | Card snapshots | One input image | Canvas | Canvas with wide bounds |
|---|---:|---:|---:|---:|
| A05s | 14.31 / 131.92 | 29.36 / 62.59 | 34.76 / 53.02 | 32.10 / 57.50 |
| A14 | 49.45 / 32.95 | 62.21 / 24.14 | 63.02 / 23.46 | 60.65 / 25.35 |
| Pixel 7 | 90.01 / 6.15 | 90.01 / 5.09 | 90.01 / 5.84 | 90.02 / 5.44 |
| Pixel 9 Pro | 118.93 / 6.79 | 120.04 / 6.33 | 118.95 / 8.21 | 120.05 / 6.22 |
| 16 Pro | 119.98 / 1.68 | 119.98 / 4.30 | 119.98 / 4.54 | 119.98 / 4.49 |
| SE | 60.00 / 5.23 | 60.00 / 6.11 | 60.00 / 5.74 | 60.00 / 5.93 |

On the A05s the direct canvas callback reached 34.76 frames/s, up from 14.31 when the producer made a separate image for each card. On the A14 the same change took the median from 49.45 to 63.02. Those are medians from one session per model. The first A05s round was slower for all four treatments. Canvas ranged from 23.15 to 35.02 frames/s and Card snapshots from 9.74 to 14.44. The Android advantage is clearest when the app would otherwise regenerate several intermediate images. Starting with a single image already recovered much of the saving.

On the 16 Pro all four methods reached the same cadence, and Card snapshots reported a shorter span than Canvas. The first One input image round also reported 1.50 ms before the next two gave 4.37 and 4.30 ms. Flutter timings alone do not explain the variation. On the Pixel 9 Pro the single-image supplier had a shorter median frame span than the direct canvas. The callback is a way to remove unnecessary producer work when the app controls drawing. A producer that already has each new frame as a Flutter image can pass it directly. There is no reason from these results to copy a hardware video texture to the CPU.

The SE stayed at 60 frames/s. Card snapshots took 5.23 ms and Canvas 5.74 ms. Across all six phones the widget study contributed another 7,776 measured frames with no parent builds during the timed sequences. Canvas and One input image matched exactly in RGB at both checked steps on every phone. The largest difference for Card snapshots was 43 codes at a channel, and for wide drawing bounds it was eight. These comparisons cover only two sampled frames per phone.

### 7.38 Hardware video inside Flutter

The [video widget](doc/USAGE.md#hardware-decoded-video) filters a fresh hardware decoder surface for every frame. This addresses a different boundary from §7.37. A Flutter texture ID alone gives the Dart blur pipeline no pixels to sample. The plugin owns the decoder and registers the final texture with Flutter. A control channel carries commands, timestamps and metadata. Playback needs no CPU image readback or full-size RGB staging image. The decoder, reduced working textures and output surface still occupy memory. We make no claim about copies inside platform or driver code.

On iOS, VideoToolbox supplies a two-plane buffer. Metal maps both planes, reduces 8×8 luma and 4×4 chroma samples on their own grids and converts the means to RGB. For a panel, the final shader also converts the sharp pixels needed outside it. On Android, MediaCodec decodes into a SurfaceTexture. A fragment shader reads the external texture once per 2×2 area. A second pass combines those values into the same 8×8 grid using four bilinear samples. Separating external reads from repeated ordinary texture reads proved important on some phones. Both platforms apply a separable filter with paired taps at a nominal σ of 48 source pixels.

We ran release Flutter builds in Firebase Test Lab on six physical phones, with two sessions per default configuration. The [source](benchmarks/ports/gles/reel.mp4) is a 128-frame, 1920×1080 AVC reel at 30 frames/s with three cuts. Each method receives the same decoded frame. The control first materializes a 1920×1080 RGBA8 texture, then reduces RGB and applies the same filter and output geometry. The contrast measures the whole route, including where conversion and averaging occur. It cannot isolate memory bandwidth or rank other video players. The first iPhone build failed to obtain a valid decoder callback and contributed no timings. Both measured sessions used the corrected build.

**Native rendering in milliseconds, direct / RGB copy.** Full and Panel both produce 1920×1080 textures. Panel preserves the sharp image outside one rounded rectangle covering about 31% of the image. Compact sends a 240×135 full blur to Flutter for enlargement. For each mode we shuffled the order of two renders per frame, excluded warm-up and probe positions, and took the median of three round medians with 108 pairs per round. iOS measures Metal GPU time. Android measures wall time from submission through a GPU wait before swapping buffers. Both exclude decoding and Flutter composition. Compare within each row.

| Phone and session | Full | Panel | Compact |
|---|---:|---:|---:|
| iPhone 16 Pro · 1 | 0.952 / 2.309 | 0.944 / 2.426 | 0.177 / 0.802 |
| iPhone 16 Pro · 2 | 0.922 / 2.054 | 0.989 / 2.368 | 0.171 / 0.938 |
| iPhone SE 3 · 1 | 0.886 / 1.717 | 1.117 / 1.857 | 0.291 / 1.082 |
| iPhone SE 3 · 2 | 0.900 / 1.722 | 1.118 / 1.833 | 0.296 / 1.105 |
| Galaxy A14 · 1 | 7.644 / 8.430 | 8.062 / 9.193 | 4.399 / 6.145 |
| Galaxy A14 · 2 | 7.870 / 9.411 | 10.082 / 11.257 | 5.886 / 7.232 |
| Galaxy A05s · 1 | 9.115 / 11.911 | 9.881 / 11.467 | 8.120 / 8.505 |
| Galaxy A05s · 2 | 9.325 / 12.182 | 11.893 / 13.806 | 8.479 / 10.923 |
| Pixel 7 · 1 | 1.327 / 1.675 | 1.698 / 1.897 | 1.120 / 1.496 |
| Pixel 7 · 2 | 1.329 / 1.651 | 1.678 / 1.884 | 1.108 / 1.500 |
| Pixel 9 Pro · 1 | 2.083 / 2.456 | 1.802 / 2.080 | 1.557 / 1.817 |
| Pixel 9 Pro · 2 | 2.377 / 2.312 | 1.774 / 1.931 | 1.687 / 2.111 |

The direct panel rendered faster in all 12 session summaries. On iPhone 16 Pro it won 311 and 301 of 324 individual comparisons. On Pixel 9 Pro it won 190 and 173, and lost the second full-blur comparison by 0.065 ms. Full blur saved 2.80 and 2.86 ms on A05s. The second A14 reported thermal status 3 throughout, where the first reported 0. These are separate sessions on the same phone models. We cannot attribute differences across them to temperature alone.

**Draw order matters.** In the first A14 panel session the direct path took 7.64 ms when drawn first and 9.67 ms when drawn second. The copy path took 8.75 and 10.12 ms respectively. As a sensitivity check we compared methods within each draw position, again using the median of three round medians. This compares different, randomly assigned frames. In each of the 12 default panel sessions the direct path was faster in both positions. The 24 differences ranged from 0.146 to 1.986 ms. They are correlated summaries from the same runs. The separate playback trials below avoid rendering each frame twice.

**Exploratory Android sessions.** In the same units, single pass gathers 16 bilinear samples per cell directly from the external texture. Sparse uses four distributed bilinear samples per cell and can alias fine patterns. Each column has its own paired copy control within that session.

| Phone | Single pass, Full | Sparse, Full | Sparse, Compact |
|---|---:|---:|---:|
| Galaxy A14 | 15.749 / 7.609 | 7.351 / 8.622 | 3.632 / 8.221 |
| Galaxy A05s | 9.992 / 11.441 | 9.092 / 11.348 | 7.985 / 8.199 |
| Pixel 7 | 2.936 / 1.916 | 1.415 / 1.748 | 1.125 / 1.573 |
| Pixel 9 Pro | 3.495 / 2.476 | 1.825 / 2.167 | 1.312 / 1.624 |

On A14 the single-pass schedule took over twice as long as its control for Full. Eliminating a pass alone does not predict performance. The dense two-pass schedule won on this phone and remains the default. Sparse had the smallest A14 Compact time in these sessions, with a larger difference from the RGB reference. These experiments vary schedules across sessions. The comparison within a session is stronger.

### 7.39 Playback and frame cost

The same release app requested 30 video updates per second while Flutter animated a separate overlay. Each of three rounds shuffled four trials covering two outputs and two routes. Each trial reopened the decoder and excluded 16 warm-up frames. **Update** is elapsed time from a Dart request to the native reply, including acquisition and waits. iOS waits for the Metal command to complete. On Android, returning from the surface swap can precede GPU completion. **Span** measures Flutter vsync through raster finish during playback, including the overlay. Native and Flutter work overlap. Adding these counters would double count time. Neither clock measures physical presentation.

**Median of three round medians in milliseconds, direct / RGB copy.** Each trial contributes 112 timed video updates. Flutter can produce more than one frame per video update.

| Phone and session | Panel update | Panel span | Compact update | Compact span |
|---|---:|---:|---:|---:|
| iPhone 16 Pro · 1 | 5.517 / 5.996 | 1.006 / 1.011 | 5.241 / 5.680 | 0.910 / 0.922 |
| iPhone 16 Pro · 2 | 5.657 / 6.084 | 1.061 / 1.048 | 5.294 / 5.754 | 1.040 / 1.043 |
| iPhone SE 3 · 1 | 6.973 / 7.759 | 1.073 / 1.117 | 5.940 / 6.934 | 1.050 / 1.102 |
| iPhone SE 3 · 2 | 6.963 / 7.818 | 1.106 / 1.224 | 5.937 / 6.947 | 1.096 / 1.135 |
| Galaxy A14 · 1 | 11.256 / 12.652 | 3.970 / 3.749 | 6.865 / 9.579 | 3.741 / 4.131 |
| Galaxy A14 · 2 | 11.286 / 13.064 | 4.083 / 4.152 | 7.043 / 9.879 | 3.978 / 4.062 |
| Galaxy A05s · 1 | 15.986 / 15.995 | 10.431 / 10.598 | 11.983 / 13.825 | 10.555 / 10.175 |
| Galaxy A05s · 2 | 14.316 / 15.428 | 4.048 / 9.719 | 12.717 / 13.550 | 10.909 / 9.697 |
| Pixel 7 · 1 | 5.279 / 4.877 | 2.532 / 2.163 | 6.742 / 4.379 | 3.069 / 2.172 |
| Pixel 7 · 2 | 4.643 / 4.401 | 2.579 / 2.414 | 5.540 / 5.875 | 2.917 / 2.901 |
| Pixel 9 Pro · 1 | 8.492 / 8.840 | 3.015 / 3.059 | 8.081 / 7.125 | 2.989 / 2.723 |
| Pixel 9 Pro · 2 | 8.410 / 8.547 | 2.935 / 3.023 | 8.114 / 7.500 | 3.043 / 2.693 |

The median panel update saved 0.43–0.48 ms on 16 Pro, 0.79–0.86 ms on SE and 1.40–1.78 ms on A14. The A14 also saved 2.71–2.84 ms per compact update. Flutter spans changed by less than 0.02 ms for the 16 Pro panel. The larger A05s shift in panel span did not repeat. Its first direct trial group also had a worse panel update p95 (30.89 vs 18.32 ms). The app can catch up after a slow start, so the measured completion rate over a post-warm-up window can exceed 30/s. There is no demonstrated increase in displayed frame rate.

Pixel 7 shows why the distinction matters. Its paired native panel renders saved about 0.2 ms, yet its median playback update took 0.24–0.40 ms longer. On Pixel 9 Pro compact updates also took 0.61–0.96 ms longer. These data do not identify a single cause among decoder waits, queueing and competition with Flutter. The two iPhones and A14 are better candidates for this optimization. Measure the intended output and device with the decoder running.

Across 20 sessions the study contains 19,440 timed native pairs and 26,880 playback updates. On five probe frames per mode the default direct and staged paths differed by at most one RGB code on iOS. On Android the peaks were three for Full, two for Compact and 15 for Panel. Mean absolute differences for these dense paths were below 0.1 codes. Sparse reached 11 codes for Full and 16 for Panel. A separate Flutter readback compared 24 color blocks against an independently decoded reference. Every session and mode averaged under one code of error on this coarse check. All timestamp sequences and three cuts were verified. The checks can detect gross playback failures but cannot establish perceptual equivalence across content. This study covers one short, silent SDR clip, one strength and one fixed panel. It does not test energy, sustained playback, synchronized audio, other players or OS-internal copies.

[Interactive charts](https://rahiche.github.io/hyperblur/benchmarks.html#decoder) · [Raw records](benchmarks/results/video-flutter) · [Protocol and validation](benchmarks/video_flutter/README.md) · [Flutter example](example/lib/video.dart)

### 7.40 Why a faster render can have a slower reply

Section 7.38 timed two synchronized renders of each already-decoded image. During playback the decoder, rendering worker, Flutter and the platform thread can overlap. To find where time actually went, we repeated the Android workload with separate clocks around the codec, surface latch, GL submission, swap and thread dispatch. Each of two sessions on each physical phone contained four shuffled rounds. The [instrumented app](benchmarks/video_flutter/pipeline.dart) used the same 1080p reel, 30 requests/s and 112 measured requests per trial. Only one method drew each frame. This also changes the workload from the paired test.

**Mean milliseconds per on-demand panel update, direct / full-size RGB copy.** Means let the measured intervals add up within each trial. Codec includes feeding compressed input, waiting for decoded output and receiving the surface signal. Submit includes the surface swap. Dispatch combines transfer onto the worker and return to the main thread. Other includes setup, Dart and platform-channel overhead. The table excludes the extra GPU wait.

| Device · session | Request | Codec | Latch | Submit | Dispatch | Other |
|---|---:|---:|---:|---:|---:|---:|
| Pixel 7 · 1 | 9.07 / 8.28 | 3.41 / 3.07 | 0.50 / 0.47 | 2.59 / 2.25 | 1.28 / 1.29 | 1.29 / 1.20 |
| Pixel 7 · 2 | 9.06 / 8.54 | 3.48 / 3.22 | 0.53 / 0.48 | 2.58 / 2.33 | 1.17 / 1.23 | 1.31 / 1.27 |
| Pixel 9 Pro · 1 | 7.70 / 8.10 | 3.01 / 3.12 | 0.56 / 0.51 | 1.97 / 1.99 | 1.08 / 1.29 | 1.08 / 1.19 |
| Pixel 9 Pro · 2 | 8.34 / 8.41 | 3.20 / 3.12 | 0.57 / 0.56 | 2.32 / 2.35 | 1.11 / 1.25 | 1.14 / 1.13 |
| Galaxy A14 · 1 | 13.00 / 14.24 | 2.30 / 2.18 | 0.62 / 0.64 | 3.03 / 2.76 | 5.69 / 7.22 | 1.37 / 1.44 |
| Galaxy A14 · 2 | 13.38 / 14.12 | 2.32 / 2.17 | 0.64 / 0.62 | 3.13 / 2.56 | 5.84 / 7.22 | 1.46 / 1.56 |

On Pixel 7 the direct route took 0.79 and 0.52 ms longer on average. The codec interval was 0.34 and 0.26 ms longer, and submission plus swap cost a further 0.34 and 0.25 ms. Most of that codec interval preceded the availability notification. These two measured differences can outweigh the 0.2 ms synchronized render advantage in §7.38. The two trials share the same decoder implementation. Different queue occupancy, clocks and competition for GPU time are possible explanations. We cannot attribute the extra codec interval to the shader from these records.

An intervention illustrates the overlap. On Pixel 7 adding a `glFinish` after the direct swap cost 1.24 and 1.21 ms at the wait itself. The delay returning to the main thread fell from 1.14 to 0.24 and from 1.03 to 0.21 ms. The wall-clock effect differed from the isolated wait. On A14 much of the direct path's advantage appeared in shorter dispatch intervals. A GPU timer alone cannot predict these results.

### 7.41 Preparing the next frame before display

The [optional backend](packages/hyperblur_video_player) implements the video_player platform interface. An app selects an absolute local file before initializing the standard `VideoPlayerController.file` and `VideoPlayer`. That file uses one HyperBlur decoder. Other files keep the registered platform implementation. This is a way to choose the producer of an external texture. It cannot import an existing player's decoder by texture identifier. The current implementation is for short silent constant-rate H.264 backgrounds. The benchmark does not compare against unfiltered playback speed.

The worker can prepare one future frame immediately after queuing the current reply. Android draws directly into the next EGL window buffer, waits for the draw and defers the surface swap. iOS renders into the next pool buffer and defers transferring its retained reference to the texture callback. Neither route needs a second full-size RGB conversion image or a CPU transfer. Both retain a future output, and pause or seek can waste work. A shorter request can therefore coexist with similar or higher total work. A paused frame 31 probe checks that the scene cut at frame 32 stays hidden until requested. Seeks discard prepared output. On Android we also drain any queued decoder frame before flushing on rewind.

**Panel playback in milliseconds, on demand / render ahead.** Each cell compares the same filtered output. Prior work is the separately timed preparation for the early route. Requests start when the backend asks for the next output and end on the native reply. Span is Flutter vsync through raster finish while the texture and an independent marker are on screen. The table uses the median of four round medians or the median of four within-round p95 values. The clocks may overlap. Data cover two sessions per Android model and one per iPhone.

| Phone · session | Request | Prior work | Request p95 | Flutter span | Span p95 |
|---|---:|---:|---:|---:|---:|
| iPhone 16 Pro · 1 | 5.26 / 0.29 | 4.81 | 6.52 / 0.51 | 0.86 / 0.89 | 1.06 / 1.10 |
| iPhone SE 3 · 1 | 6.92 / 0.57 | 6.34 | 7.80 / 0.71 | 1.22 / 1.18 | 1.44 / 1.33 |
| Galaxy A14 · 1 | 11.53 / 1.47 | 9.55 | 22.16 / 2.14 | 4.00 / 3.95 | 8.43 / 4.65 |
| Galaxy A14 · 2 | 11.48 / 1.48 | 9.60 | 22.11 / 2.20 | 4.02 / 3.96 | 8.25 / 4.69 |
| Pixel 7 · 1 | 8.40 / 1.86 | 6.79 | 19.45 / 2.36 | 3.36 / 3.40 | 5.13 / 4.57 |
| Pixel 7 · 2 | 6.57 / 1.77 | 6.22 | 15.21 / 2.55 | 2.74 / 3.14 | 4.28 / 4.66 |
| Pixel 9 Pro · 1 | 8.39 / 1.63 | 6.32 | 12.67 / 2.76 | 2.98 / 2.67 | 4.33 / 4.53 |
| Pixel 9 Pro · 2 | 7.87 / 1.86 | 7.00 | 12.96 / 2.89 | 2.79 / 2.77 | 4.75 / 4.93 |

On Pixel 7, moving only the codec stage earlier reduced median request time to 4.85 and 5.35 ms. Moving the draw as well reduced the wait to under 1.9 ms. Median Flutter span worsened by 0.04 and 0.40 ms and its p95 changed direction across sessions. On iPhone 16 Pro the 0.29 ms request depended on 4.81 ms of prior work. Neither observation demonstrates faster whole-frame rendering.

A14 had a repeatable improvement in the slower frames. Panel span p95 fell 43–45%, with all eight render-ahead round p95s lower than all eight on-demand ones. Raster p95 stayed around 3.1–3.2 ms. After subtracting build and raster from each frame's span, the p95 of the remaining interval fell from 5.37 and 5.22 ms to 0.97 and 1.00 ms. That residual can include scheduling and queueing gaps. It is not an isolated GPU cost. The first A14 session had no recorded panel frames beyond 11.11 ms on either route. The repeat had 10 of 1,219 on demand and zero of 1,248 with early rendering. Counts cover reported Flutter frames only. We do not measure physical display deadlines, power use, touch latency or sustained thermal behavior.

The stage study comprises 26,880 measured requests. The separate [player study](benchmarks/video_flutter/player.dart) adds 19,712. Every timed pass submitted all 128 timestamps. Each filtered check at startup and after forward and backward seeks was within 1.23 codes on average over 24 RGB blocks. The probe cannot detect every fine spatial or temporal error. Sessions used the nominal track rates reported on each platform, near 30 updates/s. Frame preparation is opt-in. Prefer on-demand execution when future frames are unknown or likely to be replaced.

[Interactive breakdown](https://rahiche.github.io/hyperblur/benchmarks.html#playback) · [Raw timings](benchmarks/results/video-playback) · [Protocol](benchmarks/video_flutter/README.md#playback-latency) · [Runnable example](packages/hyperblur_video_player/example/main.dart)

## 8. Where these results apply

The mobile gains depend on what the compositor can access. A known transition admits precomputed moments. Independent full-width feed items admit cached row profiles or a fresh narrow pass. Hardware video works without any retained image by distributing decoder reads differently. All three results depend on testing against an efficient alternative that can also avoid redundant full-frame work. The mathematical result explains the tradeoff between storage and accuracy for that case. It does not explain the entire measured speed gain. Competing direct paths achieved similar rates. Tests on a wider range of phones, longer thermal runs, energy measurements and controlled visual comparisons remain open.

The block-transport results in §§7.19–7.22 target known rigid motion with exact dense block means. Fractional translation and scale changes invalidate that assumption. The native two-dimensional method can also handle correctly declared independent edits. A fresh reduction remains necessary when the compositor cannot isolate the changes. The query result has a narrow information model, and single-device performance does not establish portability to phone GPUs.

The local integration rule gives periodic cancellation at a measured cost close to other 16-tap designs. For continuous radii, jointly fitting the filters reduces the level count needed for a uniform interpolation bound. The experiment also identifies a useful border fix independent of the sampling rule. No single method dominates. Prefer dense reduction for fine repeated structures, isolated highlights, or content where missing a feature is unacceptable. Use grouping when the UI semantics allow it.

The measured domain is narrow. Native tests reuse SDR inputs. The interpolation certificates span a continuum of widths, while the live probes sample a few settings. The motion certificate keeps width fixed during translation. The earlier L4 reconstruction tests in §7.7 retain the simpler residual and border handling. The tests do not establish HDR fidelity, a validated temporal lag threshold, phone battery use, sustained display cadence, or perceptual equivalence. The Android image replay measures export separately from live Flutter trials. The legacy Android and iOS showcases implement older kernels. Power traces, hardware counters, natural video and human judgments, direct upstream implementations of additional multiscale filters, and independently collected device results remain open work.
