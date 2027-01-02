# HyperBlur on reduced JPEG decodes

This experimental comparison measures an in-memory CPU request from 3840×2160 JPEG bytes through blur at nominal output σ64 to full-size quality-90 JPEG bytes. It uses the two image assets distributed with HyperBlur and the project's native CPU prototype. The new adapter is outside the Flutter package.

## Reproduction

Run `bash reproduce.sh` after unpacking this directory. It creates a fresh directory beside the scripts, leaving the recorded results intact. Use Apple Silicon macOS with Xcode command-line tools or Linux x86-64 with Clang, C++17 headers and SSE4.1, plus a Python 3.13 or 3.14 installation with venv and wheel access. A single run includes warmups, all timed trials, and separate pixel and quality checks. No cloud services are needed to reproduce. The included Q95 inputs are the exact Mac bytes. On Linux the script regenerates them from the same public originals with optimized input resizing disabled, as on the Linux test machine. The Linux JPEG files differed slightly from the Mac files. See linux/inputs.log for sizes, hashes and whether each matched the Mac. For a Linux replay on the Mac input bytes use `bash reproduce.sh --mac-inputs`. Each host uses exactly the same input bytes across all methods. Use within-host comparisons to assess speed.

The files under each recorded platform directory have these roles.

- **summary.csv** contains medians in milliseconds, stage medians, per-photo times, block range, mean and per-photo whole-image PSNR, step width and latency ratios. Stage medians need not sum to the total median. A speedup of 1.04 means the control takes 1.04 times the candidate's wall time.
- **paired.csv** compares methods on the same input within each randomized round. Positive paired savings favor the candidate. Pair counts and the range of the six block medians describe this particular run. These repeated calls to two inputs are not independent devices or a representative image corpus.
- **trials.csv** has every measured call, execution order, CPU and wall time, and encoded size. **quality.csv** records both photos against the full reference and the original sampled reference. **edges.csv** has all 16 step widths per method. **digests.json** records the two output byte hashes per method in Tokyo, Alpine order.
- **verification.txt** checks the scaled input adapter against running the unchanged dense prototype on a nearest-repeated expansion of the same decoded pixels. It also checks that the fused three-channel output, direct four-channel encoding and explicit conversion agree byte for byte. This test isolates implementation correctness. JPEG decoding at reduced resolution itself loses information relative to full decoding.

## Methods

The benchmark runs CPU only, with OpenCL disabled, a single OpenCV thread and one native caller. Each block includes four warmup rounds, then 16 timed rounds balanced between Tokyo and Alpine. Within each round all methods run once in shuffled order on the same freshly decoded byte stream. Six blocks give 96 observations per method, 48 per photo. A digest check after timing requires a stable encoded result. Input preparation, allocation of reusable scratch, reference calculations, quality evaluation and file I/O are untimed. All per-request decoding, blur, packing, full output writes, JPEG encoding and Python/native calls are timed. No network, metadata or process-start cost is modeled.

The two original 1376×768 photos are enlarged once by bicubic interpolation and encoded to quality 95. These are not native 4K camera images. Input and output use OpenCV's libjpeg-turbo backend. All image comparisons use 8-bit display-space color. The two test images are opaque.

- **HB-full** is the prior full BGR decode, BGRA conversion, original dense 32×32 HyperBlur and fitted 16-pixel reconstruction, conversion to BGR and encoding. **HB-full-packed** replaces the final conversion with direct BGR packing.
- **HB2, HB4, HB8** request 1/2, 1/4, 1/8 JPEG dimensions on each axis. The native adapter averages 16×16, 8×8 or 4×4 decoded cells respectively, keeping the same 32-pixel physical grid, two clamped guards, residual filter, vertical spline and fitted reconstruction as the full prototype. It accounts for the partial last row. The fitted ramp emits packed BGR directly using NEON on the M3 or SSSE3 shuffles on x86. The BGR-to-BGRA input conversion is included.
- **HB8-convert** uses the original four-channel drawing with an explicit BGR conversion. **HB8-bgra** submits that four-channel output directly to the same OpenCV JPEG encoder, including any alpha handling in encode time. Alpha is opaque. Check.py verifies that all three output modes give identical JPEG bytes. These packing controls isolate a fast path from the reduced-decode improvement.
- **CV8** repeats the previous OpenCV winner, using 1/8 decode and GaussianBlur at sqrt(8² − 0.25), followed by bilinear enlargement. **CV8-sep** uses a 65-tap separable Gaussian. **CV8-area2** additionally averages 2×2 cells to 240×135 and uses GaussianBlur at sqrt(4² − 0.25). **CV8-area2-sep** uses the same geometry with a 33-tap separable Gaussian. **CV8-area2-guard** supplies the reduced JPEG's original perimeter as a one-cell guard before this separable filter, then enlarges the interior. **CV8-area3** averages 3×3 to 160×90 and uses GaussianBlur at sqrt((64/24)² − 0.25). All use replicated boundaries and bilinear upsampling. The 0.25 variance correction approximates the combined box reduction and bilinear interpolation spread.
- Quality uses a normalized σ64 Gaussian of radius 256 and clamped full-decode borders. Whole-image RGB PSNR compares every pixel of each decoded Q90 output to this FP32 target. The sampled C++ cross-check visits every 31st coordinate on each axis plus the last row and column, matching the earlier measurement. The edge-width target is 164.024 pixels. Test frames include a vertical or horizontal black-to-white edge at eight phases spaced four pixels apart across a 32-pixel period. The 10–90% widths include both JPEG stages and use interpolated crossings. Similar widths do not imply identical images.

The unchanged prototype files are blur_cpu.cpp and x86.hpp, copied from HyperBlur revision 32a6ad995b87c3311d0fd80e94d377077c32f35c. The reduced-input and direct-packing experiments are reduced.cpp and reduced_linux.cpp. The shared harness consists of cases.py, measure.py, check.py, quality.py and summary.py. All results are specific to these two photos, one blur scale, compiler flags, codec builds and particular machines.

## Main findings

The fastest reduced HyperBlur route used the encoder's native BGRA support on the Mac and explicit SIMD BGR packing on Linux. If using the same BGR packing policy everywhere, the Mac median was 27.474 ms and the Linux median was 50.305 ms. The same implementation outpaced the fastest OpenCV variant in 93/96 and 96/96 matched calls respectively. Full-decode HyperBlur retained more detail by the reference metric. The full and reduced designs differ in their treatment of detail inside JPEG blocks and at the image border.

| Median end-to-end ms | M3 | Linux Xeon |
|---|---:|---:|
| Full-decode dense HyperBlur | 37.849 | 98.724 |
| Half-decode HyperBlur packed BGR | 30.853 | 65.568 |
| Quarter-decode HyperBlur packed BGR | 28.641 | 56.919 |
| Eighth-decode HyperBlur packed BGR | 27.474 | 50.305 |
| Eighth-decode HyperBlur BGRA encoder | 27.314 | 51.197 |
| Eighth-decode HyperBlur explicit color conversion | 28.265 | 55.531 |
| Prior eighth-decode OpenCV | 31.773 | 59.097 |
| Eighth-decode OpenCV plus 2× area and GaussianBlur | 28.727 | 53.739 |
| Eighth-decode OpenCV plus 2× area and separable Gaussian | 28.471 | 53.285 |
| Eighth-decode OpenCV with original border guard | 28.518 | 53.399 |
| Eighth-decode OpenCV plus 3× area and GaussianBlur | 28.481 | 52.985 |

The Linux host was a disposable Google Compute Engine n2-standard-2 in us-central1-a with two vCPUs, Debian 13, 8 GiB RAM, Intel Xeon and no GPU. The recorded input hashes differ slightly from those on the M3. Within each machine every method used the same exact pair. CPU-to-wall ratios are close to one. The VM and boot disk were deleted after results collection. All native and OpenCV comparison code is included, without cloud provisioning scripts.

## Reconstruction and kernel ablation on the M3

The separate ablation directory keeps the input fixed at the two already decoded 480×270 images and uses unmodified BGRA fit16, plain16 and cubic drawing with identical JPEG encoding. Each block has four warmups and 16 measured rounds. Four blocks yield 64 timed calls per case. To repeat in an existing Mac reproduction directory, run `source v/bin/activate`, `bash build-ablation.sh`, then `python ablation.py`. The general Mac reproduction script also runs this automatically.

The normalized radius-six Gaussian control is matched by actual second moment after truncation. kernels.json records the coefficients, variances and class masses. ablation/summary.csv reports per-stage medians. Its error columns refer to the entire unencoded 8-bit BGR output relative to direct cubic under the same kernel. The two photo metrics are averaged, with maxima retaining the worst value. PSNR is evaluated against the original σ64 full-resolution Gaussian reference before and after encoding. Repeated timing and quality checks are separate. The ablation excludes JPEG decoding.

| Phase-balanced draw | Draw ms | From decoded ms | MAE vs cubic in codes | RMS vs cubic in codes | Post-JPEG dB |
|---|---:|---:|---:|---:|---:|
| Corrected 16-pixel ramps | 1.329 | 1.404 | 0.03126 | 0.17651 | 47.778 |
| Plain 16-pixel ramps | 1.323 | 1.399 | 0.05035 | 0.22234 | 47.748 |
| Direct cubic | 5.557 | 5.635 | 0 | 0 | 47.783 |

The large draw-time gain is shared by both ramp implementations. The curvature correction cut mean absolute disagreement with cubic by 37.9% and RMS disagreement by 20.6% in this sample. Both ramps differed by at most one code per channel from cubic. The corrected ordinary Gaussian version drew in 1.327 ms and reached 47.822 dB after encoding. The phase-balanced kernel gave no measured advantage on these dense photos.

See [Comparison methods and interpretation](COMPARISONS.md) for related work and the scope of the performance claims.
