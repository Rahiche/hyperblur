# A CPU experiment in mean-preserving blur reconstruction

**On one Apple M3, reconstructing 16 adjacent pixels as a ramp cut full 4K CPU time from 6.48 to 2.13 ms.** Both paths used the original complementary sampler and the same residual. Curvature correction improved the ramp's accuracy at almost the same cost as plain interpolation. Across all eight outputs, the fitted version differed from direct cubic by at most one 8-bit level. It still failed on a texture aligned to the sparse sampler.

This is a standalone, single-threaded C++ experiment. A [separate x86-64 replication](#linux-and-windows-on-x86-64) tests the same reconstruction on Google Compute Engine. It measures CPU access to already resident pixels. The Flutter package does not invoke this executable. No claim of historical priority is made for spline approximation, fixed-point interpolation or the use of SIMD.

## Reproduce the Apple Silicon run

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

The NEON and SSE kernels round knots to eighths of one code value. For integer endpoints $A,B$ in these units, output pixel $j$ uses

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

## Apple Silicon timing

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

## Apple Silicon accuracy and visible failure cases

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

## Linux and Windows on x86-64

[The x86 implementation](x86.hpp) uses SSE4.1 instructions for the tile sums, Q3 endpoints and integer ramps. It shares the source-clamped guard, phase-constrained filter, spline code, direct reference and tests with the ARM version. The two x86 binaries use the same four synthetic inputs. A gradient with a bright disk and a deterministic grain variant replace the two photos, avoiding dependencies on platform image codecs. The two UI inputs are unchanged. Use the x86 and ARM scores within their respective input sets.

The comparison called `rolling_3box` is a local 127, 129, 127 box sequence. It uses rolling vertical sums in four 16-bit lanes, rolling horizontal sums in four 32-bit lanes, and a single normalization and RGBA8 write per square filter. It extends edge pixels again at each pass. It is a conventional full-resolution baseline with different approximation and boundary behavior from the spline pipeline. No platform CPU library is timed on x86.

### Reproduce the x86 builds

Use Zig 0.15.2 as the cross-compiler. The script targets x86-64-v2 for Linux musl and Windows GNU, keeps assertions enabled, and links static binaries. All four inputs are generated locally. From this directory run `./build_x86.sh`. Copy the corresponding binary to a temporary directory on each test machine and run the matching commands there.

Linux

```sh
./blur_cpu_linux test
./blur_cpu_linux taps > taps.txt
./blur_cpu_linux quality > quality.csv
./blur_cpu_linux masks > masks.csv
./blur_cpu_linux time > timing.csv
```

Windows PowerShell

```powershell
.\blur_cpu_windows.exe test
.\blur_cpu_windows.exe taps | Set-Content -Encoding ascii taps.txt
.\blur_cpu_windows.exe quality | Set-Content -Encoding ascii quality.csv
.\blur_cpu_windows.exe masks | Set-Content -Encoding ascii masks.csv
.\blur_cpu_windows.exe time | Set-Content -Encoding ascii timing.csv
```

The checked-in [Linux](linux/) and [Windows](windows/) directories contain the four text outputs from each system. To recompute summaries and the rational certificate from the recorded taps, use the following commands.

```sh
python3 summarize.py linux
python3 certificate.py linux
python3 summarize.py windows
python3 certificate.py windows
```

Both Google Compute Engine machines used `n2-standard-2` with 2 virtual CPUs, 8 GiB RAM and Intel Cascade Lake in `us-central1-a`. The test itself used one thread. The Debian 12 image was `debian-12-bookworm-v20261222`, kernel 6.1.0-59-cloud-amd64. The Windows Server 2022 Core image was `windows-server-2022-dc-core-v20261216`. The timings cover compute and writes to preallocated CPU memory, excluding file output, VM startup and test setup. One VM per operating system leaves host contention, scheduling, CPU frequency and cache state uncontrolled. These runs cannot isolate the effect of the operating system.

### Results on Intel Cascade Lake

Each entry shows median / p95 in milliseconds, aggregated across three runs as above. The x86 runs used the same shuffle seeds, 8 warmups and 40 timed repetitions per method and resolution. The Windows machine used build 10.0.20348. Its pay-as-you-go image reported an activation timeout during first boot on the private network. First-boot setup completed before running the workload.

| Method | Linux 1080p | Linux 4K | Windows 1080p | Windows 4K |
|---|---:|---:|---:|---:|
| Complementary, field only | 0.522 / 0.674 | 2.566 / 2.745 | 0.674 / 0.851 | 2.809 / 3.075 |
| Bit reversal, field only | 0.600 / 0.682 | 2.552 / 2.790 | 0.700 / 0.907 | 2.827 / 2.998 |
| Dense, field only | 2.230 / 2.493 | 8.128 / 9.504 | 2.271 / 2.642 | 10.074 / 11.052 |
| Complementary, direct cubic | 5.347 / 5.508 | 21.630 / 21.981 | 5.681 / 9.119 | 22.930 / 23.670 |
| Complementary, plain ramp | 1.581 / 1.774 | 6.832 / 7.040 | 1.774 / 1.952 | 7.359 / 7.816 |
| Complementary, corrected ramp | 1.578 / 1.783 | 6.849 / 7.049 | 1.813 / 2.310 | 7.306 / 7.670 |
| Bit reversal, corrected ramp | 1.596 / 1.760 | 6.869 / 7.091 | 1.826 / 2.288 | 7.353 / 7.672 |
| Dense, corrected ramp | 3.286 / 3.628 | 12.959 / 13.928 | 3.340 / 3.689 | 14.579 / 15.465 |
| Rolling three boxes | 16.278 / 16.598 | 64.643 / 65.837 | 16.901 / 17.833 | 67.819 / 69.344 |

At 4K, sharing work across 16-pixel segments yielded **3.16× on Linux and 3.14× on Windows** versus direct cubic on the same input and reducer. Plain interpolation and bit reversal were both close in speed to the corrected complementary implementation. Dense timings on the Linux VM varied appreciably. The three full 4K dense run medians were 9.13, 13.26 and 12.96 ms. This experiment tests the algorithm on two x86 operating systems, with no claims about optimized AVX2, AVX-512, multi-core or vendor implementations.

The sampled Gaussian scores, frame-wide error summaries and adversarial tests were identical in the two x86 CSV reports. At 4K the corrected ramp averaged 55.73 dB over four synthetic inputs with a 2.70-level maximum sampled error. Direct cubic averaged 55.80 dB. The mean of per-frame RMS differences from direct cubic was 0.196 levels for corrected knots and 0.201 for plain knots. Both variants differed from cubic by at most one level over every RGB pixel at both resolutions. As on ARM, each translated comb returned 8 at every tested offset. The complementary mask still returned 255 instead of 16. These results validate the tested port and preserve the known sampler limitation.

## Known integer scrolling

The [M3 experiment](scroll.cpp) uses the same single-thread sigma-64 filter and fit16 drawing routine for all three methods. Verify the archived results from the repository root with `python3 -B benchmarks/scale/update_report.py`. For new runs on Apple Silicon use the following commands.

```sh
mkdir -p build/scale
for k in 1 2 3; do
  benchmarks/cpu/scroll.sh -DHB_SCALAR_COLUMNS > "build/scale/cpu-scalar-$k.csv"
  benchmarks/cpu/scroll.sh > "build/scale/cpu-scroll-$k.csv"
done
```

The first build retains the scalar column loop. Both use vectorized row sums. The optimized build specializes the measured strip widths 1, 4, 8 and 16. The two 31-pixel cases use a one-pixel residual. Rows give microseconds per frame averaged over four successive phases. `field` ends after filtering and `draw` includes all 4K pixels. The untimed initialization provides a valid previous grid. The program checks each tile and byte of all four transported frames against a full dense run. See [Section 7.18](../../RESULTS.md#718-exact-transport-of-block-sums) for the assumptions and losses.
