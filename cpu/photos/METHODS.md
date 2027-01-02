# Experimental design

## Scope

The question is how much CPU time these implementations need for a large, isotropic Gaussian blur of the same picture, at similar measured error. Each output is 1344 × 864, or 1.161 MP. A single fixed size divisible by 32 avoids partial HyperBlur tiles and image-size rounding in the other methods. This favors regular-grid pipelines and limits generalization to other dimensions. The test covers opaque photos, a static frame and one CPU thread per request. It says little about animation, transparency, HDR, mobile GPUs, smaller sigmas or the fastest possible custom implementation of each idea.

| Target σ in final pixels | Blender radius | Blender reduction | HyperBlur nominal step | Finer control step |
|---:|---:|---:|---:|---:|
|16|48|4|8|4|
|32|96|8|16|8|
|48|144|16|16|8|
|64|192|16|32|16|
|96|288|32|32|16|

## Inputs and reference

- A fixed Python seed of 431706 sampled 330 distinct [DIV2K training images](https://data.vision.ee.ethz.ch/cvl/DIV2K/) without replacement from IDs 1–800. The first 30 are development and calibration data. The other 300 are held out of parameter selection. One crop per source counts once, regardless of the number of radii, timing repeats and controls. The manifest records source IDs, hashes, dimensions and crop positions. The selection was not hand-screened for image genre or near duplicates.
- Rotate portrait sources clockwise. Only if necessary, enlarge at the original aspect ratio by cubic interpolation. Take one center crop. Encode the input once at JPEG quality 95 with the pinned OpenCV build, then use those same bytes for every method. The decoded reference pixels are BGR. All decoded-pixel paths use identical opaque four-channel buffers in B,G,R,A order. Float inputs use the same code values divided by 255. No linear-light conversion or other color transform is applied. The CPU loops are channel independent. The results cover a display-code-space backend pipeline.
- A dedicated C++ double-precision separable convolution uses an independently computed normalized discrete Gaussian truncated at ±5σ, with source-edge replication. No resizing or low-resolution approximation is involved. At each selected output coordinate it integrates the full support from the source. Computing only the sampled outputs saves time. The regular grid uses one point every seven pixels in each dimension, an offset that varies by image and both endpoint rows and columns. This gives about 24,000 sample locations per output. The unrounded reference in 0–255 units is common to all experiments. An independent full-frame FP64 OpenCV convolution on two calibration images checks the reference at each sigma.
- For each output, compute PSNR from the mean squared error over all sampled RGB channel values, plus the 99th percentile and the maximum of absolute channel errors. Edge RMSE samples the four outer lines, with each corner counted on both incident lines. Values after the JPEG round trip include quantization and compression loss. The PSNR of a perfectly rounded byte image against the continuous reference generally has a ceiling near 59 dB. Precision changes can hide filter differences.
- Independently encode an orthogonal pair of step edges at eight positions relative to the tile grid. Estimate effective sigma separately along both axes from 10–90% width divided by 2.563103131. Both input and output JPEG effects are included on JPEG paths. The gate requires mean absolute width error at most 3% and worst absolute error at most 5% over these 16 observations per configuration. This tests strength and phase sensitivity. It cannot ensure identical frequency responses or eliminate visual artifacts.

## Algorithms and code names

**HyperBlur.** The unmodified project files are from commit 32a6ad995b87c3311d0fd80e94d377077c32f35c. The dense input path averages every source pixel in a cell with source-clamped guards. It applies the project's four-phase equal-mass kernel with corrected second moment, then cubic vertical interpolation and corrected half-cell horizontal linear segments. The byte implementation uses Q3 knots and SSE. Grid step T uses residual variance (σ/T)² − 5/12 + 1/(12T²). The adapter uses general segment lengths T/2, the corresponding correction 1/48 + 1/(24T²), and projected tap weights from hb.cpp. The sparse sampler is outside this study.

- h uses a tap radius of ceil(3σ/T). Only h32 at σ64 on decoded bytes is the original setting. Its output agrees byte for byte with the unmodified C++ pipeline across all 330 images. Fused multiply-add contraction is disabled for HyperBlur after an initial exactness check found rounding differences with contraction. The extra control o calls the project Pipeline directly at that setting.
- f uses extended support of ceil(4σ/T) with the same phase and moment constraints. It is an experimental quality improvement. The fixed fine-grid comparison uses f at half the nominal step. The nominal family uses h at the nominal step. All other radii, floating-point reconstructions and reduced-decode variants are experimental too. The floating-point variant uses normalized FP32 sums and unquantized ramps, without Q3 packing.
- For JPEG reduction by D, a T-pixel cell covers T/D decoded samples in each direction. Filtering and reconstruction stay in the physical output grid. The code never applies a full-size σ64 kernel unscaled to a one-eighth-size image.

**Blender.** b runs the [Blender 5.4 Downsampled Fast Gaussian CPU code](https://github.com/blender/blender/blob/ce56d95856e49d8ca52185d63195406d96031b11/source/blender/compositor/algorithms/intern/downsampled_gaussian_blur.cc) in a standalone single-thread host. A script checks the source SHA-256, removes GPU branches, adapts Blender vector types to Clang vector types, and retains the actual CPU filtering, level selection and reconstruction loops. A contiguous float4 host buffer and serial loop replace compositor scheduling and Result/Context. Extend Bounds is off. The algorithm selects the level, computes its own residual variance correction and tapered kernel and uses the actual padded-edge behavior. Input radius is 3σ, which the upstream function divides by three.

The [official daily build](https://builder.blender.org/download/daily/) with hash ae6115cbca7f was separately run in background mode. Its source for this file matched the pin. The Fast Gaussian node with non-color float input, full compositor precision and a 32-bit EXR output was compared to the extracted CPU function on synthetic random, constant, stripe and edge features at 384 × 288 and 1344 × 864. All ten comparisons are in validated.json. This validates the pixel mapping. Timing covers the standalone kernel, including its internal temporary buffers. It excludes application startup, graph scheduling, rendering, disk I/O and display transforms. Compiler and memory behavior may differ from a production Blender build.

**OpenCV.** Each competitor uses the pinned CPU OpenCV wheel. A low-resolution separable Gaussian uses getGaussianKernel and sepFilter2D with a ±4σ working radius, replicated borders and variance (σ/T)² − 1/4 + 1/(12T²) to approximate area reduction plus linear interpolation. One working-pixel guard on each side takes actual source edge values, including the corners. The candidates include both direct and repeated area pyramids at several scales. These tested paths do not exhaust every OpenCV algorithm or native optimization.

| Code | Implementation |
|---|---|
| c | Direct INTER_AREA reduction, Gaussian and INTER_LINEAR enlargement of the interior at the input data type |
| m | Repeated 2× INTER_AREA reduction, then the c path |
| l | As c, retaining the filtered guard through enlargement before copying a contiguous crop |
| q | Direct area reduction, float Gaussian, padded float enlargement, then rounded byte output |
| v | Like q with the guard removed before enlargement |
| r | Like c operating directly on JPEG-decoded BGR, including a three-channel encoder input |

For decoded paths the number after the letter is T. For JPEG, the first number is the decode divisor and the number after the dot is T. For example, h8.32 uses 1/8 decode then 4 × 4 dense averages and a final grid step of 32. b1 uses full decode. JPEG timings never mix decode divisors in the same quality claim.

## Timing and controls

One disposable Google Compute Engine n2-standard-8 in us-central1-a ran the experiment with no GPU. See machine.txt, cv.txt and version.txt for details. Four processes each use one distinct physical core as reported by guest topology, pinned to logical CPU 0, 1, 2 or 3. This represents concurrent requests and may expose memory contention. Each method runs on one thread. OpenCL is disabled, CPU dispatch stays enabled and library thread pools are limited. A separate one-worker control repeats σ16 and σ64 on every twentieth held-out image. A second control on every fifth held-out image uses an optimized native byte-to-float conversion for Blender and includes the original project pipeline at σ64. These subsets overlap the evaluation set.

The order of format and sigma groups and the order of methods within a repetition are randomized deterministically by image. Each worker first runs an untimed warm-up photo across the full matrix. Two measured repetitions per calibration cell and three per evaluation cell use a monotonic clock. Methods generate a complete output every time. The last repetition is sampled outside timing. Inputs are resident in memory. Reusable input, output and HyperBlur plan buffers and cached Gaussian coefficients are prepared before timed processing. Intermediate allocations inside the tested algorithms count. The common Python driver includes native call and OpenCV operation dispatch. The number of Python calls differs across paths.

- u8 starts and ends on the same contiguous BGRA8 representation. Blender needs normalized FP32 input and output conversion. The primary harness uses OpenCV multiply and convertScaleAbs. The native conversion control replaces the former. FP32 kernel timing is the cleanest comparison for Blender itself.
- float starts and ends on normalized FP32 four-channel data, with no format conversion inside the timer.
- jpeg starts with a Q95 JPEG byte array and ends with a full-size Q90 JPEG byte array in memory. All paths use OpenCV imdecode and imencode with the same defaults other than the stated decode divisor and JPEG quality. Conversion to BGRA counts under decode except for direct BGR paths. The encoder discards opaque alpha. Re-decoding for quality measurement happens outside the timer. Full and one-eighth decode are different quality budgets. Blender is included in the full-decode version. Storage, network and process overhead are excluded.
- Median elapsed time is first taken within an image. Tables report the median of those values. Ratios use the median of the per-image competitor time divided by HyperBlur time, so the ratio may differ slightly from the ratio of the displayed medians. Percentile 95% intervals use 4,000 paired photo bootstrap draws with a fixed seed. They reflect photo and observed timing variation, excluding variability between machines. Raw t0, t1 and t2 values are total wall time in ms. JPEG stage medians do not necessarily sum to the median total.

## How to interpret similar quality

These are transparent engineering tolerances for this experiment. They do not establish perceptual equivalence. Both methods must pass the width gate. On paired photos, require all four conditions below.

1. The absolute value of the median PSNR difference is at most 0.5 dB, roughly 6% RMSE.
2. The 90th percentile of the absolute PSNR difference is at most 1.5 dB.
3. Median absolute difference in each photo's 99th-percentile channel error is at most 0.25 code value.
4. Median absolute difference in edge RMSE is at most 0.25 code value.

A match in the comparison tables requires the full rule on both calibration and held-out photos. Treat ratios for unmatched rows as speed/accuracy trade-offs. Calibration explored baseline and expanded grids. The final rule and configurations were frozen before evaluating held-out timing and error. Pairs marked a_pass or b_pass meet a one-sided test in that direction, which allows improvements. That test bounds signed median and 10th-percentile PSNR loss to 0.5 and 1.5 dB and signed median tail and edge error increases to 0.25. It is not used to label two methods matched.

The tuned configuration prioritizes the fastest match to Blender, falling back to the fastest one-sided pass and then highest median PSNR. CV closest means the fastest matched OpenCV candidate for that HyperBlur setting or, when no match exists, the smallest absolute median PSNR gap. CV fastest means fastest width-valid candidate regardless of fidelity. The fixed finer-grid comparison removes speed-based selection by using the same preselected grid step and four-sigma support at all five levels. No method switches settings based on a particular held-out picture. A single calibration split, several candidate algorithms and three timing trials per image limit generalization. The multiple comparisons and intervals are descriptive.

## Credits

The [DIV2K dataset](https://data.vision.ee.ethz.ch/cvl/DIV2K/) is credited to Eirikur Agustsson and Radu Timofte, *NTIRE 2017 Challenge on Single Image Super-Resolution: Dataset and Study*, CVPR Workshops 2017, and Radu Timofte et al., *NTIRE 2017 Challenge on Single Image Super-Resolution: Methods and Results*, CVPR Workshops 2017. No photographs or Blender binaries are redistributed here. Blender's source and shim retain GPL-2.0-or-later licensing. HyperBlur's original code retains its MIT license.
