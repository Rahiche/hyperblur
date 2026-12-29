# A CPU experiment in mean-preserving blur reconstruction

**On one Apple M3, reconstructing 16 adjacent pixels as a ramp cut full 4K CPU time from 6.48 to 2.13 ms.** Both paths used the original complementary sampler and the same residual. Curvature correction improved the ramp's accuracy at almost the same cost as plain interpolation. Across all eight outputs, the fitted version differed from direct cubic by at most one 8-bit level. It still failed on a texture aligned to the sparse sampler.

This is a standalone, single-threaded C++ experiment. It measures CPU access to already resident pixels. The Flutter package does not invoke this executable. No claim of historical priority is made for spline approximation, fixed-point interpolation or the use of SIMD.

## Reproduce

Run in this directory on Apple Silicon with Xcode command-line tools and Python 3. The final commands regenerate the tracked measurements and print summaries.

```sh
./build.sh
./blur_cpu test
python3 certificate.py
./blur_cpu quality > quality.csv
./blur_cpu masks > masks.csv
./blur_cpu time > timing.csv
python3 summarize.py
```

[The C++ implementation](blur_cpu.cpp) supports a fixed σ of 64, an image width divisible by 32 and height of at least 32. It processes four RGBA8 channels independently. All test inputs are opaque sRGB. It makes no conversion to linear light. The self-test checks all 65,536 integer ramp endpoint pairs, individual tile means against direct enumeration on a partial-height image, and both half-intervals of every cubic basis function.

## Reconstruction

The inputs are FP32 tile means, including two extra tiles of clamped source pixels on each side. The radius-six residual uses the [phase-balanced weights](../../RESULTS.md#32-complementarity-and-the-residual). At each display row we evaluate the vertical cubic once per coarse column. The remaining curve along x is a uniform cubic B-spline in units of whole tiles.

Let $s(t)$ be this curve, $S=32$ source pixels per tile and $n=16$ pixels per horizontal segment. At each knot use

$$
k(t)=s(t)-c s''(t),\qquad c=\frac{2n^2+1}{24S^2}.
$$

An ordinary linear interpolant uses $c=0$. To see where the correction comes from, write the cubic in local coordinates $u$ over a segment of length $d=n/S$. The $n$ pixel centers have $u_j=(j+1/2)/n$. Their average of $u(1-u)$ is $(2n^2+1)/(12n^2)$. The difference between the chord and the cubic at $u$ equals

$$
\frac{d^2u(1-u)}{6}\big[(2-u)s''(t)+(1+u)s''(t+d)\big].
$$

By symmetry its mean equals $c$ times the average of the endpoint second derivatives. The corrected chord therefore has **exactly the same discrete mean as the cubic over every complete 16-pixel segment** before quantization, including segments adjacent to the image boundary. This is a local integral constraint. The pointwise values can differ.

Only two knot formulas are needed per tile. At an integer knot the coefficients are $(1/6-c,2/3+2c,1/6-c)$. At a half knot they are $(1/48-c/2,23/48+c/2,23/48+c/2,1/48-c/2)$. They are positive and sum to one. Adjacent segments share an endpoint. The resulting continuous curve can change slope at the knots.

The NEON kernel rounds knots to eighths of one code value. For integer endpoints $A,B$ in these units, output pixel $j$ uses

$$
\left\lfloor\frac{(31-2j)A+(1+2j)B+128}{256}\right\rfloor.
$$

The numerator fits in 16 unsigned bits. Two consecutive RGBA pixels fit in one register. Adding $4(B-A)$ advances both by two pixels. Wrapping intermediate differences are valid modulo 65536. Narrowing shifts and contiguous stores complete the row. There is no full-size horizontal intermediate.

### Bounding reconstruction error

[The certificate](certificate.py) uses exact rational arithmetic on the binary FP32 filter weights exported by the executable. At each of 32 horizontal phases, subtract the direct cubic coefficients from the fitted coefficients and convolve the difference with the stored residual $h$. Denote this vector by $e$. It sums to zero. Over independently bounded coarse values in $[0,255]$, the maximum absolute error is $255\lVert e\rVert_1/2$ times the vertical residual mass. The vertical spline is a convex combination. Clamped borders only identify entries, which cannot increase this bound. Endpoint rounding adds at most $1/16$ of a code value by convexity.

| Spacing | Knot choice | Peak before quantization | Bound incl. endpoint rounding |
|---:|---|---:|---:|
| 32 | Plain | 3.91301 | 3.97551 |
| 32 | Corrected | 2.45167 | 2.51417 |
| 16 | Plain | 0.97538 | 1.03788 |
| 16 | Corrected | 0.55384 | 0.61634 |

For 16-pixel corrected segments, rounding both outputs to integers therefore leaves at most one level of disagreement in this model. These bounds compare reconstruction from the **same reduced field**. They exclude roundoff during FP32 operations and any differences introduced by sampling, choice of blur kernel or transfer function. An upper bound greater than one does not by itself establish a two-level error.

## Timing

Apple M3, macOS 26.3 (25D5087f), Apple Clang 17.0.0, arm64, `-O3 -mcpu=native -ffp-contract=fast`. Each of three runs used 8 warmups and 40 timed repetitions per method and resolution. Every repetition shuffled the methods on a common input, rotating through four sources. Figures are the median of three run medians and the median of three nearest-rank p95s in milliseconds. [Raw times](timing.csv) include output writes and all image-dependent work. Allocation, setup, reference generation, image decoding, display and any GPU transfers are outside the timer. No core pinning or cold-cache flush was used.

| Method | 1080p median | 1080p p95 | 4K median | 4K p95 |
|---|---:|---:|---:|---:|
| Complementary, field only | 0.107 | 0.236 | 0.775 | 0.951 |
| Bit reversal, field only | 0.133 | 0.230 | 0.797 | 0.935 |
| Dense, field only | 0.317 | 0.504 | 1.254 | 1.540 |
| Complementary, direct cubic | 1.572 | 1.731 | 6.477 | 6.883 |
| Complementary, plain ramp | 0.453 | 0.579 | 2.169 | 2.421 |
| Complementary, corrected ramp | 0.441 | 0.590 | 2.130 | 2.345 |
| Bit reversal, corrected ramp | 0.443 | 0.566 | 2.145 | 2.317 |
| Dense, corrected ramp | 0.604 | 0.823 | 2.601 | 2.972 |
| Accelerate vImage, three boxes | 9.657 | 10.317 | 30.775 | 31.699 |

Field timings stop after reduction and the two residual passes. Sparse variants load 64 source pixels with paired 8-byte reads. Both access all 32 rows, so hardware may still fetch an entire tile in cache lines. The dense variant accumulates all 1024 pixels with NEON. The direct cubic path uses four-channel vector arithmetic and precomputed phase weights. A more specialized cubic implementation may close part of the gap. Corrected and plain ramps have the same instruction structure. Small timing differences between them and between the two sparse permutations are inconclusive.

The Accelerate comparison applies 127×127, 129×129 and 127×127 boxes to RGBA8 with `vImageBoxConvolve_ARGB8888`, `kvImageEdgeExtend` and `kvImageDoNotTile`. The nominal combined per-axis σ is about 63.83. All three passes process the whole image and extend their own boundaries, so their edge behavior and memory traffic differ. This comparator represents one conventional CPU approximation. No inference about all Apple blurs, multithreaded performance or other devices follows.

## Accuracy and visible failure cases

[Quality data](quality.csv) cover two 1376×768 JPEGs scaled in sRGB to each target and two translations of a procedural scene with thin lines, text-like strokes, a circle and a checkerboard. The reference is a normalized, separable FP32 discrete Gaussian with radius 192 and source clamping. We measured the Cartesian product of every 31st x and y plus the final row and column, giving 2,268 points at 1080p and 8,875 at 4K. The step visits different phases of the 32-pixel grid. The PSNR column averages the four image scores per resolution. The peak is the largest sampled channel error in 8-bit levels. It is insufficient to certify a whole-image maximum.

| Method | 1080p dB | 1080p peak | 4K dB | 4K peak |
|---|---:|---:|---:|---:|
| Complementary, direct cubic | 51.90 | 3.62 | 52.96 | 3.54 |
| Complementary, plain ramp | 51.76 | 3.62 | 52.83 | 3.54 |
| Complementary, corrected ramp | 51.83 | 3.62 | 52.91 | 3.54 |
| Bit reversal, corrected ramp | 51.44 | 6.22 | 51.37 | 12.00 |
| Dense, corrected ramp | 55.09 | 2.24 | 55.66 | 2.92 |
| Accelerate vImage, three boxes | 41.79 | 42.23 | 44.64 | 42.23 |

Separately, comparisons with direct complementary cubic and horizontal/vertical neighbor checks covered **every RGB pixel**. Correction reduced the average of per-frame RMS disagreement with direct cubic from 0.235 to 0.200 levels at 1080p and from 0.218 to 0.191 at 4K. Peak disagreement was one level for both ramp variants. No method produced an adjacent-pixel step exceeding two levels on these images. A small first difference alone cannot establish perceptual smoothness. Bit reversal had higher PSNR on both photographs at both resolutions. Its largest sampled error came from the unshifted 4K synthetic UI.

[Translated pattern tests](masks.csv) used the central 256×256 pixels of a 768×768 image. At all 32 offsets, every method returned red level 8 for horizontal, vertical and diagonal period-32 line combs. With white 2×2 blocks only at the complementary sample positions, the corrected ramp returned 255, reversal 128 and dense and vImage 16. The roles of the two sparse methods reversed on the reversal mask. The reconstruction improvement cannot recover information lost by sparse sampling. Use dense reduction when the source may contain such patterns.
