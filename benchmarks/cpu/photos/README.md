# Native HyperBlur vs OpenCV and Blender Fast Gaussian

**Historical study.** The measured library used the fitted path, now available as `HYPERBLUR_FITTED`. The [AVX2 and NEON study](../../results/cpu-dispatch) compares the new default with that implementation in the same runs.

[Precise vs ImageJ on every photo](../../results/cpu-precision) · [Earlier three-mode comparison](../../results/cpu-rematch) · [Library](../../../native/cpu) · [Intel data](../../results/cpu-native) · [AMD data](../../results/cpu-amd) · [Arm data](../../results/cpu-arm) · [ImageJ and other CPU contenders](../../results/cpu-contenders) · [Replay](#replay-the-native-study) · [Previous prototype](#historical-prototype-results)

## Three CPU comparison

**At σ32, 48, 64 and 96 the Release library beat the frozen high-quality OpenCV pipeline on all three tested CPUs.** Its lead was strongest on decoded pixels at σ64. JPEG decoding and encoding narrowed it. OpenCV won at σ16 with full JPEG input and output on every host, and with decoded pixels on AMD.

![Paired OpenCV time divided by HyperBlur time for five sigmas on Intel Xeon, AMD EPYC and Arm Ampere Altra](comparison.svg)

The table and plot show **OpenCV time divided by HyperBlur time**. Above 1× favors HyperBlur. Each value is the median of 300 within-host photo ratios. Every comparison in this table passed the [aggregate quality rules](#measurement-protocol) on both the calibration and evaluation sets. Each image was processed by one CPU thread.

| σ | Xeon pixels | EPYC pixels | Altra pixels | Xeon JPEG | EPYC JPEG | Altra JPEG |
|---:|---:|---:|---:|---:|---:|---:|
| 16 | 1.07× | 0.89× | 1.03× | 0.93× | 0.85× | 0.94× |
| 32 | 2.11× | 1.61× | 2.16× | 1.26× | 1.15× | 1.25× |
| 48 | 1.72× | 1.28× | 2.02× | 1.19× | 1.08× | 1.24× |
| 64 | 3.55× | 3.04× | 4.30× | 1.37× | 1.27× | 1.43× |
| 96 | 3.35× | 2.85× | 4.09× | 1.37× | 1.26× | 1.42× |

### Timings at σ64

Median milliseconds per image. The last columns give the paired HyperBlur speed ratios and 95% intervals across photos. Blender includes conversion to and from float using the compiled input adapter. It represents isolated Fast Gaussian CPU loops in a serial host adapter. It excludes application and graph overhead.

| CPU and workload | HyperBlur | OpenCV | Blender | vs OpenCV [95% interval] | vs Blender [95% interval] |
|---|---:|---:|---:|---:|---:|
| Xeon pixels | 2.03 | 7.19 | 37.05 | 3.55× [3.52–3.57] | 18.34× [18.28–18.44] |
| EPYC pixels | 1.30 | 3.94 | 27.39 | 3.04× [3.01–3.06] | 21.12× [21.07–21.15] |
| Altra pixels | 1.93 | 8.30 | 148.91 | 4.30× [4.27–4.36] | 77.29× [77.19–77.43] |
| Xeon JPEG | 14.44 | 19.85 | 50.04 | 1.37× [1.36–1.38] | 3.45× [3.42–3.48] |
| EPYC JPEG | 10.32 | 13.10 | 36.54 | 1.27× [1.26–1.27] | 3.55× [3.52–3.58] |
| Altra JPEG | 15.27 | 21.78 | 162.32 | 1.43× [1.42–1.43] | 10.62× [10.53–10.73] |

All 300 photos met the per-image PSNR, p99 and edge tolerances against both headline competitors at σ64 on every machine. HyperBlur also won every σ64 timing pair. The one-worker control at σ64 also favored HyperBlur over OpenCV on decoded pixels, by 3.49× on Intel, 2.92× on AMD and 4.43× on Arm. The intervals above reflect photos under the main four-worker workload. The recorded HyperBlur PSNR, p99 error, maximum error and edge RMSE agreed to five decimal places across hosts for all 3,000 held-out photo, workload and sigma combinations. This compares sampled metrics, without establishing pixel identity.

The σ16 result is weaker. For decoded pixels, HyperBlur won 291 of 300 photos on Intel, 5 on AMD and 299 on Arm. On JPEGs it won 10 on Intel and just one each on AMD and Arm. At σ48 on decoded pixels, HyperBlur scored more than 0.5 dB above the frozen OpenCV setting on 115 of the 300 photos on each machine. The per-photo gaps, extra fine-grid controls and individual times are in the [Intel](../../results/cpu-native/pairs.csv), [AMD](../../results/cpu-amd/pairs.csv) and [Arm](../../results/cpu-arm/pairs.csv) pair tables. The lower-precision OpenCV paths missed the match criteria at every tested setting, even when they were faster.

### What changed between machines?

- The original N2 Intel Cascade Lake run is preserved. The new N2D AMD EPYC 7B13 and T2A Arm Ampere Altra runs used the same release source, compiler version, pinned dependencies, 30 calibration and 300 independent evaluation photos, five sigmas, randomization, thread counts and controls. All three VMs ran in the same Google Cloud zone. Four independent single-threaded requests ran on distinct cores. Each session also has 15 one-worker repeats.
- The source PNGs and Q95 input bytes matched the [manifest](../../results/cpu-photos/manifest.csv). One enlarged calibration photo required [using the identical x86-generated JPEG on Arm](../../results/cpu-arm#reproducing-the-one-enlarged-input). All 300 evaluation inputs regenerated directly on both new hosts. JPEG tests use full decode, actual output conversion and full-size Q90 encoding. These runs do not use decoder downscaling.
- HyperBlur uses SSE2 pixel kernels on x86 and NEON on Arm. The OpenCV builds differ in acceleration, including IPP on x86. The Blender adapter was compiled separately for each CPU. Both x86 adapters passed ten whole-frame executable checks. On Arm, 1/10 full-frame float hashes matched AMD and the largest difference across 10,240 sampled channel values was 5.96e-08 on a 0–1 scale. This is an indirect Arm check.
- The Blender timing difference is particularly large on Arm. Its standalone float kernel alone took 32.18 ms on Intel, 25.18 ms on AMD and 144.27 ms on Arm at σ64. The gap persists without byte conversions. These data do not identify why the adapter ran more slowly on Arm or establish equivalent float-output quality or an application-level speedup.
- These are within-host comparisons of specific builds. Memory, compiler code generation and VM scheduling can all affect the results. Bootstrap intervals describe the sample of photos on one VM per host type. They cannot measure CPU-family variation, GPU behavior or the cost of a complete Blender compositor.

### Is the library the fastest?

**A separate [Intel comparison with ImageJ, Rust libblur, FFmpeg, CImg and an AVX2 control](../../results/cpu-contenders) found a faster implementation.** At σ64 the specialized AVX2 area-reduction and bilinear path took 1.20 ms at 58.77 dB, versus the library's 1.95 ms at 58.80 dB in that same session. It won on all 300 photos, with every pair within 0.25 dB and the edge and p99 limits. Its code is restricted to the benchmark dimensions on AVX2/FMA hardware. The [follow-up study](../../results/cpu-dispatch) brings this approach to the general-purpose library and measures Arm and JPEG performance separately.

## Original Intel session

**On Intel the largest win over the frozen high-quality OpenCV pipeline was at σ64.** On 300 held-out images it took 2.03 ms versus 7.19 ms for decoded pixels, a paired **3.55×** speedup. From JPEG bytes to JPEG bytes the speedup was **1.37×**. At σ16 OpenCV won the JPEG comparison. The results support using HyperBlur for wide, high-fidelity CPU photo blurs on this host. GPU performance, interactive rendering and HDR are separate questions.

### What was timed

This run built the then-current CMake Release shared library and invoked its public C ABI. Google Compute Engine provided one n2-standard-8 VM with an Intel Cascade Lake Xeon at 2.80 GHz. Four independent workers each used one CPU thread. The original 30 calibration and 300 held-out DIV2K photos were verified by both source and cropped JPEG SHA-256. Every image was 1344 × 864. The held-out set produced 15,900 records and 47,700 timed calls. See the [measurement protocol](#measurement-protocol).

OpenCV used the high-quality pipeline selected on the original calibration split. Those settings were fixed before the new run. Blender used the upstream 5.4 downsampled Fast Gaussian CPU loops in a serial host adapter, with a compiled byte-to-float input conversion and rounded byte output. The new check against the official 5.4 alpha executable differed by at most 4.18 × 10⁻⁷ on a 0–1 scale over ten tests. The comparisons exclude application startup and graph scheduling.

Cells show median **milliseconds / PSNR in dB**. Higher PSNR means closer to the unrounded Gaussian reference. Ratios are medians of paired times, so dividing the displayed medians can give a slightly different result. Above 1× favors HyperBlur. The last two columns count HyperBlur's timing wins and the number of absolute PSNR gaps at most 0.5 dB against OpenCV, each out of 300.

### Decoded four-channel bytes

| σ | HyperBlur | OpenCV | Blender + conversion | vs CV | vs Blender | Wins vs CV | Within 0.5 dB |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | 8.96 / 58.83 | 9.55 / 58.81 | 43.36 / 58.84 | 1.07× | 4.83× | 291 | 300 |
| 32 | 3.64 / 58.82 | 7.68 / 58.78 | 38.61 / 58.83 | 2.11× | 10.61× | 300 | 299 |
| 48 | 4.21 / 58.86 | 7.19 / 58.43 | 37.05 / 58.68 | 1.72× | 8.84× | 300 | 185 |
| 64 | 2.03 / 58.80 | 7.19 / 58.74 | 37.05 / 58.80 | 3.55× | 18.34× | 300 | 300 |
| 96 | 2.17 / 58.85 | 7.26 / 58.87 | 36.69 / 58.57 | 3.35× | 16.96× | 300 | 300 |

At σ64 the paired 95% photo-bootstrap intervals were **3.52–3.57×** vs OpenCV and **18.28–18.44×** vs Blender's byte pipeline. The median effective sigmas were 63.98, 64.18 and 63.98 for HyperBlur, OpenCV and Blender. All 300 pairs passed the 0.5 dB, edge and 99th-percentile error limits against each rival. The one-worker control gave 3.49× vs OpenCV on 15 of those photos.

**Conversion cost matters.** At σ64 the original OpenCV-based input conversion put Blender at 48.86 ms. Native conversion lowered the byte-to-byte pipeline to 37.05 ms, including a 32.18 ms float kernel. This study compares complete byte paths. It does not claim an 18× advantage at matched FP32 fidelity. The original-grid FP32 variant had substantial fidelity differences in the [earlier controls](#prototype-float-controls).

**A distribution-level match can hide per-photo differences.** All five headline settings passed the original quality gates on both splits. At σ48, HyperBlur was more than 0.5 dB closer to the target on 115 photos. With the extra OpenCV step-8 control, all 300 were within 0.5 dB and HyperBlur was 1.85× faster. Against Blender's native conversion, the within-0.5 dB counts were 300, 300, 250, 300 and 239 in increasing sigma order. The remaining differences favored HyperBlur.

### JPEG bytes in and out

OpenCV and libjpeg-turbo decoded the full Q95 input and encoded full-size output at Q90 in memory. The last result from each set of repetitions was decoded again outside the timer for quality measurement.

| σ | HyperBlur | OpenCV | Blender + conversion | vs CV | vs Blender | Wins vs CV | Within 0.5 dB |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | 21.75 / 50.68 | 20.37 / 50.36 | 56.14 / 50.68 | 0.93× | 2.58× | 10 | 258 |
| 32 | 16.06 / 51.15 | 20.33 / 51.13 | 51.48 / 51.14 | 1.26× | 3.18× | 300 | 300 |
| 48 | 16.69 / 51.30 | 19.84 / 51.21 | 49.82 / 51.25 | 1.19× | 2.98× | 300 | 293 |
| 64 | 14.44 / 51.39 | 19.85 / 51.38 | 50.04 / 51.39 | 1.37× | 3.45× | 300 | 300 |
| 96 | 14.59 / 51.52 | 19.89 / 51.52 | 49.54 / 51.46 | 1.37× | 3.39× | 300 | 300 |

At σ64 HyperBlur spent about 9.14 ms on decoding and input conversion, 2.00 ms on the filter and 3.27 ms encoding. The paired 95% interval was **1.36–1.38×** vs OpenCV. The one-worker control gave 1.37×. Against Blender's native conversion pipeline the 95% interval was 3.42–3.48×. At σ16 the frozen OpenCV configuration won 290 times. The extra finer OpenCV setting brought all 300 within 0.5 dB, with a much smaller 1.03× advantage for HyperBlur. Both controls are in the paired CSV.

### How to use the Intel result

- For decoded wide blurs the library won 1,491 of the 1,500 photo/sigma comparisons against the frozen high-quality OpenCV settings. On full JPEGs it won 1,210. Each photo contributes five strengths, so these are repeated observations on 300 images.
- If larger errors are acceptable, faster OpenCV configurations change the answer. At σ16 on decoded pixels, repeated byte halving took 2.80 ms at 53.02 dB versus 8.96 ms at 58.83 dB for HyperBlur. At σ64 on JPEGs, the direct BGR path took 14.25 ms at 50.53 dB. All ten lower-precision comparisons missed the match criteria.
- The finer library and the previous prototype had identical recorded PSNR, p99, maximum and edge errors to five decimal places in all 3,000 held-out photo/mode/sigma cases. This checks measured fidelity. The historical 4.08× result used different code and a different run. The corresponding release figure in this Intel session is **3.55×**.
- This is evidence about specific implementations, codec settings, CPU concurrency and input distributions. It cannot establish performance on other workloads. The photo bootstrap measures variation across images on one machine. See the [hardware replication](#three-cpu-comparison) and the separate [expanded comparison](contenders).


## Replay the native study

For an exact replay or a source-hash check, first follow the [earlier revision instructions](dispatch#earlier-source-revision) in a temporary copy. The original commands use the default constructor, which now selects the area filter for wide blurs. Archived timing and quality analysis without `--check-sources` still works in the current tree.

The archived measurements can be verified without downloading images or installing Blender. The first command needs only standard Python. The second also checks all bootstrap intervals using NumPy and the exact measured sources. The last command audits one host against the prototype. Source hashes refer to the measured revision.

```sh
python3 benchmarks/cpu/photos/architectures.py
python3 benchmarks/cpu/photos/architectures.py --bootstrap --check-sources
python3 benchmarks/cpu/photos/report.py --audit-prototype
```

For a new full run use Linux x86-64 or AArch64 with at least four physical cores available, Python 3.11 or later, CMake, Ninja and Clang with C++20 support. The tested environment used Python 3.13.5 and Clang 19.1.7. The build script downloads and verifies the [pinned Blender source](blender). Download the [DIV2K training HR ZIP](https://data.vision.ee.ethz.ch/cvl/DIV2K/DIV2K_train_HR.zip) separately. The combined image archive is about 3.53 GB. Run from the repository root.

```sh
d=benchmarks/cpu/photos
work=$(mktemp -d)
python3 -m venv "$work/env"
. "$work/env/bin/activate"
python -m pip install -r "$d/requirements.txt"
bash "$d/build-study.sh" "$work/build"
python "$d/study.py" --build "$work/build" \
  --archive /path/to/DIV2K_train_HR.zip --out "$work/results"

# Independent pixel check when Blender 5.4 is installed.
(cd "$work/build/blender" && blender -b -t 1 --factory-startup \
  --python-exit-code 9 --python validate_blender.py)
cp "$work/build/blender/validated.json" "$work/results/"

python "$d/report.py" --data "$work/results" --write
python "$d/report.py" --data "$work/results" --bootstrap
```

A local replay without the external executable can omit its two validation commands. The report will flag the missing check. The two archived x86 runs include all ten executable checks. On Arm follow the [input and validation notes](../../results/cpu-arm) to use the identical enlarged calibration JPEG and the sampled cross-check. The runner refuses existing output directories, source mismatches and changes to the encoded input bytes. A codec mismatch calls for checking the library versions. The [evidence guide](../../results/cpu-native) describes measurements, file names and quality thresholds. See [the small runner](#run-the-current-library-against-both-competitors) for arbitrary photos or a quick smoke test.

## Run the current library against both competitors

On macOS or Linux, use CMake, a C++17 compiler and Python with NumPy and OpenCV. Clang with C++20 is needed only for the optional Blender code. The commands below use a fresh environment and perform a small deterministic smoke run with a synthetic image.

```sh
d=benchmarks/cpu/photos
cmake -S native/cpu -B build/cpu -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON
cmake --build build/cpu --config Release
python3 -m venv build/cpu-python
. build/cpu-python/bin/activate
python -m pip install -r "$d/requirements.txt"
lib=build/cpu/libhyperblur.so
if [ "$(uname)" = Darwin ]; then lib=build/cpu/libhyperblur.dylib; fi
python "$d/run.py" --library "$lib"

# Optional. Fetch the pinned Blender source, verify SHA-256 and build a serial adapter.
python "$d/blender/build.py" build/cpu-blender
python "$d/run.py" --library "$lib" --blender build/cpu-blender/blender.so
```

Supply `--images path/to/first.jpg path/to/second.png` for local photos. The runner uses the same orientation, crop and input encoding procedure as the study. To replay the 300 held-out sources, download the [DIV2K training HR ZIP](https://data.vision.ee.ethz.ch/cvl/DIV2K/DIV2K_train_HR.zip) separately. Keep the archive outside the project. Its SHA-256 is `9d0b9c463f6e35b6c62cc6a930ee2224f670b34c1df841a57670f9acf0f6c335`. Each PNG and generated JPEG is checked against the recorded digest. A different codec build may produce different input bytes. Use the pinned dependencies to reproduce the recorded inputs.

```sh
python "$d/run.py" --library "$lib" --blender build/cpu-blender/blender.so \
  --div2k /path/to/DIV2K_train_HR.zip --repeats 3 --csv build/cpu-photos.csv
```

Omit `--blender` for OpenCV alone. Use `--limit 5` for the first five held-out photos and `--mode u8` or `--mode jpeg` for a single path. The CSV must be a fresh file. The runner uses one worker, fixed calibrated grid choices and randomized, warmed full-output repetitions. It reports separate per-image quality and speed without assigning an automatic equivalence label. The full cloud run used four simultaneous single-threaded workers plus a separate one-worker control. Performance can vary with memory load, hardware and compiler.

## Measurement protocol

- A deterministic sample without replacement from the 800 [DIV2K](https://data.vision.ee.ethz.ch/cvl/DIV2K/) training images used Python seed 431706. The first 30 calibrated the settings and 300 independent sources were held out. Portraits were rotated clockwise. One image required bicubic enlargement. Each source contributed just one centered frame. Color processing used opaque, display-coded BGRA with independently filtered channels. No automatic scene-linear transform was applied.
- The FP64 oracle uses a normalized separable discrete Gaussian truncated at ±5σ with source-edge clamping. It uses the entire support at sampled outputs. Sampling covers approximately 24,000 positions per image using every seventh pixel with a varying origin plus the outer edges. PSNR uses RGB error over this grid. An independent full-frame FP64 check agreed within 1.28e-12 code values. The new runner evaluates the same convolution with double-precision weight matrices.
- Eight edge shifts along two axes estimate effective sigma from 10–90% step width divided by 2.563103131. Mean absolute relative error must be at most 3% and worst at most 5%. The absolute median paired PSNR gap must be at most 0.5 dB and the 90th percentile of absolute gaps at most 1.5 dB. The median absolute gaps in per-image 99th-percentile absolute error and outer-edge RMSE must each be at most 0.25 byte value. Both splits must pass. These are engineering tolerances, without a perceptual test.
- OpenCV uses area reduction, an edge guard from actual source rows and columns, a low-resolution separable Gaussian and linear enlargement. Grid step T uses working variance `(σ/T)^2 - 1/4 + 1/(12*T*T)` and a four-sigma radius. The high-quality path preserves float precision through enlargement before final rounding. Faster integer paths are included in the runner. Other optimized pipelines are possible.
- Blender uses its [pinned downsampled Fast Gaussian implementation](https://github.com/blender/blender/blob/ce56d95856e49d8ca52185d63195406d96031b11/source/blender/compositor/algorithms/intern/downsampled_gaussian_blur.cc) with radius 3σ and Extend Bounds off. Ten checks against the official 5.4 alpha executable verified the standalone loops on each x86 build. Arm used the [cross-architecture probes](blender). Its compiler and allocator can differ from the application.
- The original prototype and Intel release runs used an N2 Xeon. The two replications used AMD Milan and Arm Ampere Altra. All three native runs used Debian 13, Clang 19.1.7, Python 3.13.5, NumPy 2.6.0 and OpenCV 5.1.0.95 with libjpeg-turbo 3.1.2-70. The x86 wheels enabled IPP 2026.1.0, while the AArch64 wheel reported NEON and no IPP. Four pinned single-threaded workers used separate guest physical cores. No GPU or OpenCL. Each worker warmed up once. Per-photo orders used seed 721223 + image index. Two calibration and three evaluation trials were timed with a monotonic clock. Plan creation, disk I/O and scoring were outside timing. Python dispatch and internal intermediate allocations counted. Ratios use paired photo medians and 4,000 bootstrap draws with seed 651079. Intervals describe this sample on this host.
- The HyperBlur prototype extended the dense CPU source at commit `32a6ad995b87c3311d0fd80e94d377077c32f35c` with FP contraction disabled. Its fine-grid steps were 4, 8, 8, 16, 16. The [native tests](../../../native/cpu/tests/test.cpp) pin output hashes from that adapter for all five settings on a deterministic 1344 × 864 pattern. The current library additionally handles arbitrary sizes, padding and fractional sigma.

Dataset credit goes to Eirikur Agustsson and Radu Timofte, *NTIRE 2017 Challenge on Single Image Super-Resolution: Dataset and Study*, and Radu Timofte et al., *NTIRE 2017 Challenge on Single Image Super-Resolution: Methods and Results*, CVPR Workshops 2017. Images and binaries are excluded. The optional [Blender adapter](blender) is separately GPL-2.0-or-later. It is never linked into the MIT library.

## Historical prototype results

[Historical raw measurements](../../results/cpu-photos) · [Prototype headline CSV](../../results/cpu-photos/headline.csv)

The historical experiment used the **fine-grid, four-sigma prototype** on Google Compute Engine. The [new runner](run.py) calls the public C ABI of the current library. Only this section reports historical prototype numbers. The older [fixed σ64 benchmark](../) uses a coarser grid and shorter kernel. It remains available as a separate experiment.

### Prototype on decoded four-channel bytes

Each row covers the same 300 held-out DIV2K images, at 1344 × 864. The cells give median milliseconds and median PSNR in dB to an independent Gaussian. The OpenCV column uses its fastest matching configuration from calibration. Ratios are medians of paired time ratios and can differ from ratios of displayed times.

| σ in pixels | HyperBlur | OpenCV | Blender 5.4 CPU with conversion | Speed vs CV | Speed vs Blender pipeline |
|---:|---:|---:|---:|---:|---:|
|16|7.56 / 58.83|9.75 / 58.81|55.27 / 58.84|1.29×|7.32×|
|32|3.00 / 58.82|7.70 / 58.78|50.69 / 58.83|2.54×|16.76×|
|48|3.58 / 58.86|7.33 / 58.43|49.29 / 58.68|2.06×|13.72×|
|64|1.77 / 58.80|7.34 / 58.74|49.29 / 58.80|4.08×|27.62×|
|96|1.92 / 58.85|7.44 / 58.87|48.97 / 58.57|3.82×|25.42×|

At σ64, all 300 inputs were faster with the fine HyperBlur prototype and within 0.5 dB of both comparisons. The paired 95% photo-bootstrap interval vs OpenCV was 4.04–4.14×. The old 32-pixel-step, three-sigma prototype took 1.53 ms at 57.01 dB, missing Blender's fidelity. The fine version uses step 16 and a 16-tap radius at this strength. The code changes make a measurable quality difference.

Averages can hide variation. In order of increasing σ, the numbers of individual comparisons within 0.5 dB were 300, 299, 185, 300 and 300 vs OpenCV and 300, 300, 250, 300 and 239 vs Blender. At σ48, using the finer OpenCV grid of 8 instead of 16 put all 300 within 0.5 dB of HyperBlur at 2.23×. The match criteria below describe the distribution across photos.

### Prototype float controls

The standalone [Blender CPU loops](blender) consume normalized four-channel floats. Timings in the table include converting both input and output. A separate 60-photo control with a faster native input conversion reduced the observed σ64 gap to 21.02×. The comparison covers neither Blender startup nor compositor scheduling. A one-worker, 15-photo control produced 4.10× vs OpenCV on decoded σ64 pixels.

With FP32 buffers throughout, the original-grid HyperBlur extension at σ64 scored 61.56 dB at 4.68 ms, Blender 74.35 dB at 31.79 ms and the fine HyperBlur extension 76.84 dB at 4.29 ms. These float results failed the two-sided matching rule. There is no equal-quality FP32 speed claim here. The public API operates on interleaved bytes.

### Prototype JPEG input and output

OpenCV decoded the same Q95 bytes and encoded full-size Q90 output using libjpeg-turbo 3.1.2-70. Times include format conversion, processing and codecs, all in memory. Quality is measured after re-decoding the result against the same unrounded reference.

| σ | HyperBlur ms | OpenCV ms | Blender pipeline ms | Speed vs CV | Speed vs Blender pipeline |
|---:|---:|---:|---:|---:|---:|
|16|20.23|20.88|68.39|1.02×|3.36×|
|32|15.75|20.88|63.81|1.32×|4.03×|
|48|16.35|20.30|62.18|1.24×|3.81×|
|64|14.54|20.54|62.13|1.42×|4.26×|
|96|14.56|20.38|61.89|1.40×|4.25×|

At σ64 the median scores were 51.39, 51.38 and 51.39 dB, with a paired 95% interval of 1.403–1.424× vs OpenCV. A faster three-channel OpenCV path came close at 14.26 ms and 50.53 dB, outside the quality tolerance.

The **separate reduced-decode experiment** used the nominal HyperBlur grid and one-eighth JPEG decoding. At σ64 it reached 9.18 ms at 46.95 dB against matched OpenCV's 10.14 ms at 46.92 dB, a 1.11× paired advantage. It sacrificed fidelity relative to full decoding. The library accepts decoded full-size pixels. Reduced decode and FP32 variants remain historical controls.

### Verify prototype measurements

From the repository root, the standard-library check verifies the source split, raw pairings, trial medians, measured widths, per-method summaries, quality gates, OpenCV choices and headline ratios. The bootstrap check also needs NumPy.

```sh
python3 benchmarks/cpu/photos/verify.py
python3 benchmarks/cpu/photos/verify.py --bootstrap
```
