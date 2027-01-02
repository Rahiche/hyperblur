# How much speed survives a matched Gaussian comparison?

**On one Apple M3 CPU thread, the new lsStrip path took 26.95 and 26.74 ms at 3840×2160, σ64.** It agreed byte for byte with the independently rounded Gaussian on all six native crops, as did two slower versions, an FP64 FFT, and a separately tested sliding DCT with added direct correction. The most informative speed result is **28–30% less time with the same observed output** when replacing conventional sparse source dots by the new strip calculation behind the same screen.

There is also strong negative evidence. Ten constructed inputs defeat the early rounding tests, even with the work-limit fallback. The measurements support a fast approximation for ordinary byte photos on this machine. Exact rounding for arbitrary inputs and speed leadership over all published implementations remain open.

[Algorithm and bound](METHOD.md) · [Frozen comparisons](DESIGN.md) · [Full tables and tails](results/summary.txt) · [Raw results](results/) · [Renderer](render.py) · [Previous study](../challenge/README.md)

## Comparisons on six 4K photographs

One-shot milliseconds are the median of six per-photo medians in separate launches. All native methods consume a fresh RGBA8 array and write a full RGBA8 output. The last column counts **differing RGB bytes** out of 149,299,200 against the independent target. All alpha bytes stayed opaque. Pitch, channel packing, sampling phase, reference and edges matter at these tolerances.

| Method | Launch A / B, ms | Different bytes |
|---|---:|---:|
| Previous tier3 | 15.84 / 15.71 | 79 |
| Precise-derived balanced3 | 17.90 / 17.97 | 118 |
| New quick | 21.72 / 21.80 | 2 |
| Finite-target fit alone, plain4 | 21.99 / 22.48 | 8 |
| **lsStrip** | **26.95 / 26.74** | **0** |
| **strip**, primary | **30.92 / 31.08** | **0** |
| lsDot | 37.69 / 37.95 | 0 |
| wide, primary | 39.20 / 39.86 | 0 |
| dot | 40.17 / 41.22 | 0 |
| Production Precise | 50.31 / 51.00 | 1,815 |
| Sliding DCT-V, 8 harmonics | 161.16 / 162.02 | 199 |
| Sliding DCT-V, 9 harmonics † | 174.91 / 175.32 | 131 |
| Sliding DCT-V, 10 harmonics | 187.59 / 188.30 | 112 |
| Sliding DCT-V, 12 harmonics | 209.37 / 209.24 | 79 |
| Sliding DCT-V, 8 plus direct check ‡ | 212.67 / 215.65 | 0 |
| vDSP real FFT, FP64 | 362.44 / 363.83 | 0 |

[Main A](results/main_37219.csv) · [Main B](results/main_55783.csv) · [Quality](results/quality_main.csv) · [† Intermediate order and stabilized recursive filter](results/quality_more.csv) · [‡ Additional comparator](results/quality_extra.csv)

- **Isolate the cost.** In the primary strip vs dot comparison the same first 23,254 flags led to 3,637 finer queries and 1,515 last-stage decisions. Median paired dot/strip ratios were 1.307 and 1.316. With an additional finite-target least-squares screen, 453 decisions remained. Replacing that many full FP64 source dots with strip queries left only four full dots. Paired lsDot/lsStrip ratios were 1.389 and 1.393, minimum 1.344 across the 12 pairs. The median time differences were 10.74 and 11.21 ms. The comparison includes planning and the data-dependent memory behavior. At 1080p on two development inputs the same paired ratio fell to 1.126.
- **Compare equal output.** The independently implemented FP64 FFT was 13.44× / 13.63× slower than lsStrip by paired medians. As a stronger post-hoc control, give the 8-harmonic DCT a 1e−5 rounding-distance check and the same optimized FP64 source evaluator. It matched all six reference images. In these [additional](results/extra_2791.csv) [launches](results/extra_7633.csv), lsStrip took 26.88 / 27.62 ms, a paired 7.97× / 7.78× advantage. This guarded DCT is a local hybrid. The published recurrence alone did not reach byte equality at the orders tested on 4K.
- **Compare near-equal accuracy.** The frozen secondary rule requires at most one miss per million overall, peak ≤0.50001 code and zero perimeter misses. Nine harmonics was the fastest measured DCT order that passed. On a final [paired run](results/fallback_11123.csv) and [repeat](results/fallback_35877.csv), its median time was 175.68 / 175.32 ms against 15.77 / 15.80 for tier3 and 26.88 / 26.49 for lsStrip with a work-limit fallback. Paired ratios were 11.11× / 11.11× and 6.53× / 6.63× respectively. Tier3 and DCT12 had equal total counts, yet tier3 passed every PSNR, p99, perimeter RMS and peak comparison against DCT12 on only 1/6. The median PSNR of both was 58.9178600 dB. At this point almost all the error is unavoidable integer quantization.
- **Ablations that failed.** Reducing the final screening width to 0.5e−6 saved about 2.5 ms and lost a byte. The fastest version with both narrower screens took 20.46 / 20.19 ms and missed two. The 4K library crop exposed errors that several hundred small photographs did not. Default HyperBlur took 2.64 / 2.67 ms with 6,008,154 different bytes and a peak of 1.118 codes. The more accurate implementation costs time.

## Verification and failures

The target is a normalized discrete Gaussian, radius 5σ including endpoints, independently applied in both axes with replicated boundaries to the original encoded RGB bytes. No linearization, intermediate quantization or resampling of the native inputs. Round the final real value with floor(x + 0.5). A **miss** is an absolute error above 0.500000001, which excludes near ties. The perimeter metric concatenates four edges and includes corners twice.

[Scoring](score.py) uses the parent [SciPy FP64 FFT oracle](../quality.py) with padded lines and a different transform length and implementation from vDSP. A direct clamped spatial matrix at 17 × 19 probes per frame agreed within 6e−13 codes. [Integer interval sums](audit.py) on all 28 primary values within 1e−7 of a rounding boundary confirmed every reference decision. The closest, duck green at (3042,1924), lies between 20.499999999429 and 20.499999999483 and rounds down. [Numerators and denominators](results/direct.csv)

| Scored separately | RGB values | lsStrip different | tier3 different | DCT10 different |
|---|---:|---:|---:|---:|
| Six native 4K, σ64 | 149,299,200 | 0 | 79 | 112 |
| [100 Berkeley validation](results/quality_validation.csv), σ64 | 46,320,300 | 0 | 23 | 15 |
| [200 Berkeley train](results/quality_train.csv), σ64 | 92,640,600 | 0 | 46 | 36 |
| [Two 1080p crops each at σ32 and σ96](results/quality_width.csv) | 24,883,200 | 0 | 16 | 12 |
| **Total** | **313,143,300** | **0** | **164** | **175** |

These are 310 cases from 306 images. Four 4K subjects returned from the previous work. The [library](https://commons.wikimedia.org/wiki/File:Library_Congress_October_2016-1.jpg) and [duck](https://commons.wikimedia.org/wiki/File:Tufted_Duck_09_05_2025_02.jpg) were new. The 1080p crops reuse these subjects. [Gallery URLs and hashes](gallery.txt). Both [Berkeley](https://www2.eecs.berkeley.edu/Research/Projects/CS/vision/bsds/) splits were unused for tuning. The 200-image split was a further post-hoc challenge, with no training on its contents. It differs from the test split used previously. The small images, 481×321 or transposed, were scored only. At 1080p lsStrip took 7.03 / 6.92 ms at σ32 and 8.23 / 8.22 at σ96.

**Deliberate failures matter.** [Alternating 127/128 and 0/255 checkerboards](results/quality_stress.csv) fill the budgets at 1080p. Raw lsStrip makes 680,802 and 1,228,828 misses respectively. Peak stays below 0.500017. Near ties also cause many byte disagreements between two FP64 FFTs, even with zero misses. The optional [fallback](fallback.py) detects a filled budget and recomputes the whole frame with vDSP. It returned those FFT bytes on both patterns, taking 111–114 ms versus 101–102 ms for the FFT alone. The worst fallback visit was 114.14 ms. Noise and border fixtures had zero RGB differences with lsStrip, with no second render. No tested natural frame reached a budget.

[Adversarial inputs](witness.py) use the sign of a model-kernel difference and then adjust integer pixels to place the true red response about 1e−5 below a half-code. Across five σ values and two constructions per σ, the actual strip, wide, lsStrip, fallback and even dot paths all rounded the designated value **up on 10/10**. None triggered a frame rerender. DCT9, DCT10 and vDSP got all ten right. This isolates a limitation of the earlier decisions. The [final point estimate](METHOD.md) has a conditional bound of 7.618e−9 codes at σ64. It cannot repair a point it never sees. [Witnesses and hashes](results/witness.csv)

## Earlier implementations and test limits

- [Sugimoto and Kamata](https://www.jstage.jst.go.jp/article/mta/3/1/3_12/_article) and [Otsuka et al.](https://fukushima.web.nitech.ac.jp/paper/2020_vcip_otsuka.pdf) motivate the sliding DCT-V. The latter found it fastest among their DCT implementations. [rivals.cpp](rivals.cpp) implements its two-FMA recurrence per harmonic, plus DC, with NEON, replicated initialization and blocked transposes. [Order-dependent radius search](compare_cpu.py) minimizes discrete squared kernel error from 2σ + 1 through 5σ, with unit DC, outside the clock. The high orders select 5σ. These are local implementations. The authors' [SlidingConv DCT5](https://github.com/fukushimalab/SlidingConv/blob/4fed0db437d4dcfe1f704ecc1d9d99286ce0a230/src/computeSlidingFunc.cpp#L1435-L1440) uses a float buffer and mirrored interior. Its Halide schedule was not timed. An optimized line-parallel implementation could narrow the gap.
- The [SIMD comparison](https://www.mdpi.com/2076-3417/14/11/4664) recommends second-order Vliet–Young–Verbeek for floating point. We tested that and higher orders using [IPOL's pole data](https://dev.ipol.im/~getreuer/code/doc/gaussian_20131215_doc/gaussian__conv__vyv_8c_source.html). The original fifth-order state map was numerically poor at large σ. Exclude it from comparisons. [Refactoring into two biquads and a first-order section](sections.h) restored agreement with all 623,004 independent spatial check bytes. It took 130.89 / 130.97 ms on 4K with 2,273,363 differences. FP32 low-order DCT and VYV show drift. FP64 DCTs and FFT passed direct checks. [Initial validation](results/spatial.csv) · [Repaired](results/sections.csv)
- The accurate FFT uses Accelerate real radix-2 transforms, overlap-save length 2048 and a real kernel spectrum. A 4096 trial and FP32 are in the [development sweep](results/control_9087.csv). [Getreuer](https://www.ipol.im/pub/art/2013/87/) covers the main Gaussian convolution families. We also ran the actual [ImageJ](https://github.com/imagej/ImageJ/blob/v1.54p/ij/plugin/filter/GaussianBlur.java) built-in and [Schmid plugin](https://imagej.net/ij/plugins/gaussian-blur.html). At tolerance 0.0002 they took 184 / 289 ms. Plugin tolerance 1e−6 took 622 ms with 2,093 differing bytes. [Java timings](results/java.csv). Blender's [pinned CPU loops](../../../cpu/photos/blender/README.md) in the project's serial adapter took 110 / 129 ms with 5,752,171 differing bytes. Blender received float RGBA with both conversions free and native edge handling. These contextual tests do not establish a matched-quality speed ratio.
- [Spline pyramids](https://bigwww.epfl.ch/publications/unser9305.pdf), [optimized multiscale convolution](https://pages.cs.huji.ac.il/danix-lab/cglab/projects/convpyr/data/convpyr-small.pdf), [libass's cascade and least-squares design](https://github.com/libass/libass/blob/master/libass/ass_blur.c#L26-L38) and [Ziv's adaptive precision](https://doi.org/10.1145/114697.116813) predate this work. The next comparison tests **fitting a smooth kernel before clipping its shift coefficients, then repairing a truncated Gaussian at individual uncertain outputs with four moving strips and a retained exact integer projection**. The residual bound, direct checks and matched ablations support the mechanism. Most of the total speed advantage over dense algorithms comes from the existing multiscale design.

The decisive next test is a separately optimized implementation of the closest multirate competitor, using the same replicated target, both with and without this final correction. Freeze the screens and compare across CPUs on new native material, graphics and independently generated near-half patterns. Any universal rounding claim also needs bounded earlier screens or a reliable fallback for sparse adversarial errors.

## Protocol and replay

Apple M3, 8 GB, macOS 26.3, Apple Clang 17, C++17 with -O3 -mcpu=native -ffp-contract=off and explicit FMA intrinsics. One unpinned CPU thread, no cross-image result reuse. Exclude codecs, display, hashing, verification and externally preallocated input/output arrays. Include binding, setup, workspace allocation, all pixels, correction and destruction. Two warm sweeps, randomized method order and rotated images, five timed visits per main case in each process, three for secondary sets, four for the additional guarded DCT. Sample each result and check whole-output hashes on warm and final visits against separate quality runs. [Main timing code](protocol.py). OpenJDK 24.0.1 used one active CPU, SerialGC and four visits in one JVM, with a free in-place input reset.

The primary lsStrip measurements have pooled p95 27.68 / 28.27 ms and maxima 27.82 / 29.14. A separate reused-plan experiment with strip took 29.99 / 30.11 ms with a 173.94 ms outlier. The two primary tier3 medians fall under 16.67 ms, with one visit reaching 16.92. These numbers give no real-time guarantee. The [ASan and UBSan test](results/sanitizer.txt) covered 800 plans including 400 padded, misaligned prototype plans run twice. A clean rebuild reproduced the coefficient export, bound, direct intervals and renderer output hashes on the duck and checkerboard.

From this directory on Apple Silicon with Xcode tools, using the tested Python 3.14.3 or compatible environment, run

```sh
work=$(mktemp -d)
python3 -m venv "$work/env"
. "$work/env/bin/activate"
python3 -m pip install -r ../requirements.txt
export PYTHONPATH=../challenge:.. PYTHONDONTWRITEBYTECODE=1 OPENBLAS_NUM_THREADS=1
bash build.sh "$work/demo"
python3 render.py "$work/demo" ../../../../docs/assets/tokyo_neon.jpg "$work/out.png" --sigma 64
shasum -a 256 -c source.sha256
shasum -a 256 -c results.sha256
python3 report.py | diff - results/summary.txt
python3 bound.py results/coefficients.csv.gz | diff - results/bound.csv
```

The prototype accepts opaque 8-bit inputs, 2–8192 pixels per axis, separate PNG output and σ in 32, 48, 64, 80, 96. Default is lsStrip with the work-limit fallback. Select raw lsStrip, strip, tier3, dct9 or fftd11 with `--method`. Full replay with a JDK and public downloads is `bash replay.sh "$work/replay"`. It keeps dependencies, generated comparison code, photos and fresh measurements in scratch. Production and earlier research files are unchanged.
