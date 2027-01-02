# Variable blur on iPhone 16 Pro

[GPU comparisons](Results/paired.csv) · [All variants](Results/speed.csv) · [Quality by image and mask type](Results/agreement.csv) · [Absolute errors](Results/quality.csv) · [Swift package](../README.md)

## Results

<!-- begin measurements -->
Median GPU duration for the complete variable blur, in milliseconds. Positive savings favor HyperBlur. The final column counts the 20-frame blocks where HyperBlur had lower median GPU time.

| Run | Output | Levels | Mask | HyperBlur | MPS pyramid | Time saved | Blocks |
|---|---|---:|---|---:|---:|---:|---:|
| survey | 4K | 3 | band | 1.904 | 2.366 | 19.5% | 6/6 |
| survey | 4K | 6 | band | 2.616 | 3.170 | 17.5% | 6/6 |
| survey | 4K | 6 | iris | 2.195 | 2.605 | 15.7% | 6/6 |
| survey | 1080p | 6 | band | 1.894 | 2.178 | 13.0% | 6/6 |
| confirm | 1080p | 6 | band | 1.641 | 1.991 | 17.6% | 11/12 |
| confirm | 4K | 6 | iris | 2.817 | 3.107 | 9.3% | 12/12 |
| confirm | 4K | 6 | band | 2.985 | 3.466 | 13.9% | 12/12 |
| confirm | 4K | 3 | band | 2.837 | 3.139 | 9.6% | 12/12 |

Mean absolute RGB error at 4K, measured in code values from 0 to 255. Both masks and level counts are included. Each win means lower mean error for one pose and level count.

| Run | Reference | Content | HyperBlur | MPS pyramid | HyperBlur wins |
|---|---|---|---:|---:|---:|
| survey | Full MPS | all | 0.2626 | 0.5496 | 17/20 |
| survey | Full MPS | photo | 0.2466 | 0.4045 | 12/12 |
| survey | Direct Gaussian | all | 0.6720 | 0.8791 | 16/20 |
| survey | Direct Gaussian | photo | 0.6510 | 0.7175 | 12/12 |
| survey | Full MPS | pattern | 0.5563 | 1.5189 | 4/4 |
| survey | Direct Gaussian | pattern | 1.3316 | 2.1823 | 4/4 |
| survey | Full MPS | edge | 0.0168 | 0.0155 | 1/4 |
| survey | Direct Gaussian | edge | 0.0754 | 0.0609 | 0/4 |
| confirm | Full MPS | all | 0.2606 | 0.5435 | 17/20 |
| confirm | Full MPS | photo | 0.2453 | 0.3915 | 12/12 |
| confirm | Direct Gaussian | all | 0.6532 | 0.8542 | 15/20 |
| confirm | Direct Gaussian | photo | 0.6578 | 0.7068 | 11/12 |
| confirm | Full MPS | pattern | 0.5508 | 1.5277 | 4/4 |
| confirm | Direct Gaussian | pattern | 1.2269 | 2.0930 | 4/4 |
| confirm | Full MPS | edge | 0.0166 | 0.0152 | 1/4 |
| confirm | Direct Gaussian | edge | 0.0655 | 0.0576 | 0/4 |
<!-- end measurements -->

## Where the difference matters

An editor with a moving oval focus region is a good fit. At 4K with six wide blur strengths and a texture mask, HyperBlur saved 0.410 ms in the survey and 0.290 ms in the confirmation. Against the direct Gaussian, its average absolute RGB error on the corresponding photo cases was 0.418 vs 0.513 in the survey and 0.424 vs 0.502 in the confirmation. That is 18.4% and 15.6% less error. All six photo comparisons favored HyperBlur. The differences are small on a 0–255 scale. [See the breakdown by mask and strength count.](Results/agreement.csv)

Across both jobs, HyperBlur had lower direct Gaussian error on 23 of 24 photo cases and all eight pattern cases. MPS had lower error on all eight step edges. HyperBlur also had lower median and p95 GPU time in each workload in each job. Both methods fit inside 8.33 ms at p95 for this offscreen stage. Neither job measured how many frames the display presented.

The [survey variants](Results/speed.csv) help separate the effects. Skipping unused regions saved 6.2% on the six-strength 4K band compared with computing every grid point. Splitting the initial reduction into two passes took 0.5–4.0% less median time than fusion in the survey. The fused default had slightly lower mean error across all content (0.672 vs 0.680 against the direct Gaussian). Only the fused default was retested against the MPS pyramid. The thermal state stayed nominal during the survey and fair during confirmation, so compare methods within each job.

## Test design

Two Firebase Test Lab game-loop jobs used the iPhone 16 Pro model, Apple A18 Pro GPU, iOS 18.3 and Xcode 16.4 Release builds. The runs may have used different handsets. No video recording was enabled. All timing is for **one offscreen blur and composition into a complete BGRA8 render target** at the indicated resolution. Timing excludes generating the source and mask, presentation, CPU readback and video decoding. A display FPS or battery conclusion would require a separate test.

Each round generates one new sharp texture from the project’s two 1376 × 768 photos, with motion and a wipe. The iris uses an animated, quarter-size R8 mask. The tilt-shift band is computed analytically. Each method sees the same base pixels for a given round. The Apple pyramid modifies only the higher mip levels. The output pass, variance interpolation and sharp-region shortcut are identical. The comparison includes building the grids or pyramid every time. The GPU interval runs from command-buffer start to end. Separate wall-clock columns cover command construction, encoding, submission and waiting. Each command finishes before the next starts, so the test measures serial latency.

* The survey rotates five methods through all slots and reverses direction every five rounds. Each workload has 20 warm-ups and 120 measured inputs. It includes the fused default, the MPS pyramid, the same HyperBlur algorithm without band culling (Dense), a 4 × 4 box shortcut (Box) and separate first stages (Split).
* The confirmation repeats the default against MPS in reverse workload order with different animation phases. Both methods get 20 warm-ups and 240 measured inputs per workload. The methods alternate first position and swap the starting order every pair. No latency outliers are removed.
* Savings are one minus the ratio of median GPU times. The p95 is nearest rank. Wins count matched frames. Blocks group consecutive sets of 20 frames without crossing workload boundaries. Frequency scaling and contention can affect absolute times. Compare within a row. The two sessions do not establish behavior across Apple hardware.

## What was optimized

The [variable plan](../Sources/HyperBlurMetal/VariableBlur.swift) uses one shared source reduction. A 16 × 16 group in the [Metal kernel](../Sources/HyperBlurMetal/HyperBlur.metal) emits a quarter-resolution image and an eighth-resolution field. Shared memory carries the intermediate values with a one-sample overlap on each side. Later fields share binomial reductions at strides 16 and 32. Strengths below 24 use an 8-pixel grid, those below 48 use 16 pixels and the rest use 32 pixels. Only the two neighboring strengths are reconstructed at a given output location. The final fragment stage writes directly into the destination. No full-resolution image per blur strength is required.

A band has explicit support bounds. The axis passes test whether a location can contribute to the band after including reconstruction and vertical filter support. This uses the mask to skip work at the appropriate scales. For general texture masks, the shader bypasses unnecessary samples at the sharp and maximum endpoints, but builds the full set of compact fields. The grid spacing varies by strength, not by individual pixel within one field.

The [Apple implementation](../Examples/Glass/App/Track.swift) builds a four-level MPSImageGaussianPyramid, samples its quarter and eighth views for narrow transitions, and runs MPSImageGaussianBlur on the eighth-size field for every wide level. It compensates for the prefilter variance, interpolation and mip origins. All comparisons use clamped edges. At 4K the wide MPS filters operate on 480 × 270 pixels. Both stacks have the sharp input, two narrow levels and three or six geometrically spaced wide strengths from 12 to 60 source pixels.

## Quality and limitations

The [checks](../Examples/Glass/App/Measure.swift) run after timing at 4K. Each job tests 10 poses at each of the two level counts, split equally between the band and iris. Twelve cases use the two animated images, four use a high-frequency pattern and four use a step edge. This represents repeated views, not 20 independent photos. Results are errors in 8-bit RGB code values. Smaller values mean closer agreement. These measurements do not rank subjective appearance.

1. **Direct Gaussian.** The [independent reference shader](../Examples/Glass/App/Glass.metal) evaluates a normalized discrete Gaussian at the actual per-pixel sigma for 2,048 stratified locations per case. It uses float accumulation over a square extending to ceil(3.75 σ) on either side, and the sharp value for σ ≤ 0.2. There is no interpolation between blur levels in the reference. Each method sees the same points. This is the main approximation-quality check.
2. **Full MPS.** All narrow and wide levels come from full-size MPSImageGaussianBlur calls, including 2.3 and 5 pixels. Full MPS uses the same interpolation as the two tested approaches. Every seventeenth pixel contributes, for 1,463,718 RGB channels per case. This measures compatibility with a discretely sampled MPS effect. The earlier shared-narrow-level demo used a different reference and is not used here.

Sharp synthetic patterns can still have large point errors near the narrow end of the ramp because a blend between sharp and soft does not behave exactly like an intermediate Gaussian. Consult the peak and RMSE columns as well as the mean. Masks control softness and cannot account for foreground occlusion.

## Reproduce

From this directory, `python3 summarize.py` regenerates the summary CSVs from the four original files using only the Python standard library. `./compile.sh mac && ./mac.sh mac` runs the separate Mac study. For a short check, set `QUICK=1` on mac.sh. Run `HYPERBLUR_BENCHMARK=1 swift test -c release` from the package root for local tests.

For physical tests, `./package.sh survey` signs a local game-loop archive with your Apple Development identity. `./phone.sh survey` uploads it to the configured Firebase project and can incur device charges. `./fetch.sh survey` retrieves the app's CSVs. Substitute confirm in all three steps to run the second protocol. Use a fresh copy to preserve the included measurements. The package also supports ordinary interactive builds without any cloud integration.

[First timing log](Results/survey-times.csv) · [First error log](Results/survey-quality.csv) · [Confirmation timing log](Results/confirm-times.csv) · [Confirmation error log](Results/confirm-quality.csv)
