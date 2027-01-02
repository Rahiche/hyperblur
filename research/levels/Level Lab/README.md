# Level Lab

[Explore the two physical iPhone runs](iPhone%20results.html) · [Open the Xcode project](Source/LevelLab.xcodeproj) · [Inspect the individual runs](Results/Summary.csv)

The viewer works offline. Drag its divider over the actual images read back from an iPhone 16 Pro. Choose **Difference ×128** to see changes that are hard to perceive. The upper menu selects a measured workload. The lower menu selects one of the two saved 4K image pairs. Try **480 × 270 / FP32** to see the larger effect of skipping work on a denser grid.

## What changed on the phone

Both runs passed on the iPhone 16 Pro target in Firebase Test Lab. The app reported iPhone17,1, Apple A18 Pro GPU and iOS 18.3.2 (22D82). Each run had 96 matched observations per mode per stage per setting, with 12 prior warm-up rounds. Both jobs reported nominal thermal state before and after each configuration. They could have used different handsets. Allocation sizes matched between runs.

| 4K output and grid | Stored image saved | Including scratch | GPU build, 12 → 13 bits | Full GPU pipeline, 12 → 13 bits | Full savings in each run |
|---|---:|---:|---:|---:|---:|
| 120 × 68 FP32, benchmark spacing | 192 KiB | 384 KiB | 79.56 → 69.19 µs | 4.0714 → 4.0640 ms | 0.05%, 0.43% |
| 480 × 270 FP32 | 2.11 MiB | 4.22 MiB | 1.5815 → 1.3447 ms | 5.7161 → 5.4958 ms | 3.62%, 3.87% |
| 960 × 540 FP16, exploratory | 3.98 MiB | 7.97 MiB | 2.9071 → 2.5036 ms | 6.3161 → 5.9028 ms | 6.61%, 6.36% |

Reported times are pooled medians. Saving one of seven stored slices saves 14.29% of the stack in each case. On the comparison grid, the source and output dominate. Working textures fall from 66.5625 to 66.1875 MiB, a 0.56% decrease. The full-frame saving is negligible there. The denser FP32 case saved about 0.22 ms per frame, with a lower sample time in all 192 matched poses. A 13-bit control that retained seven levels took 5.7182 ms in that setting. The useful change comes from eliminating a filtered image.

There are six configurations in the [summary](Results/Summary.csv). In particular the 1080p FP16 run changed from a 2.32% gain to a 0.33% loss, with substantial variation in absolute time. Treat that result as inconclusive. Pooled medians can be unlike either within-session ratio. The 4K ×8 FP16 runs each saved about 2.47%, for example, while the pooled medians give 3.18%. Check both sessions before making a device claim. The study measures GPU elapsed time, without drawing conclusions about battery life or presented FPS.

## Play the effect

The native Apple silicon Mac app renders the same Metal kernels using the local GPU. Drag across the scene to position and tilt the sharp band. Reset focus returns to automatic motion. Pause to hold a pose, or choose a photo. Select either bit depth, **Split** to see both, or **Δ ×128** for amplified RGB differences. Live GPU includes drawing the preview. Split and difference mode evaluate both stacks. The numerical comparison always benchmarks one method at a time and uses its own matched animation sequence, regardless of playback state.

Press **Run comparison** and then **Why 13 bits?** for the local measurement and the adversarial patch. The 12-bit and 13-bit labels concern only the interpolation weight. They are independent of FP16 or FP32 texture storage and the final 8-bit RGBA image. The recorded iPhone numbers are in the viewer. The app always measures the device running it. Simulator performance has no interpretation as phone performance.

For a personal iPhone, open Source/LevelLab.xcodeproj, choose the Level Lab iOS scheme, select your device and signing team, and run a Release build without GPU capture or validation. The project targets iOS 16+ and macOS 13+ and requires Metal with nonuniform compute dispatch. Xcode 16.4 built the simulator, physical-device and native Mac targets here. The iOS target needs no external Swift packages. Firebase re-signs its own test build. No provisioned installation for a personal phone is included.

## From the theorem to the shader

[Levels.swift](Source/App/Levels.swift) reads the same mathematical positions as the checked interpolation model. The seven-level labels are derived from the second moments of the integer proposals in [r9-c4](tests/r9-c4.json). The six-level positions come from the successful 8,191-denominator construction in [threshold](tests/threshold.json). Only the moments are used. The app solves for the normalized 19-tap filter at each position with four equal-mass residue classes and applies it separably. Coefficients are uploaded as floats. The two stacks use different positions, as required by their constructions.

[Blur.metal](Source/App/Blur.metal) performs the same sequence for each version. A full-sized BGRA8 source pans and dissolves between two 1376 × 768 project images. A common grid uses 16 bilinear samples per cell with clamped borders. The final partial row at ×32 extends the edge. Two passes apply the 19 taps without prematurely quantizing the weights. For each output pixel, variance v lies in [2, 10.3125]. The shader chooses the adjacent stored fields, calculates t from variance, then explicitly uses round(t m)/m with m = 4,095 or 8,191. Spatial interpolation uses manual bilinear FP32 or hardware linear sampling for FP16. The blend across levels always uses float arithmetic. A smooth focus band mixes in the original. Frame generation and comparisons include all output pixels at the stated dimensions. The photos are resampled to that size. There is no camera or video decoder in this workload.

The theorem applies to ideal exact samples with fixed endpoints, two adjacent reads, continuous variance requests and worst-case pre-packing channel error at most two on the common grid. Its σ labels range from 48 to 104 via v = σ²/1024 − 1/4. Denser grids preserve the mathematical problem on the grid and produce lighter blur in output pixels. The theorem does not certify GPU arithmetic, spatial resampling, photo quality or full-resolution Gaussian fidelity.

[Audit.swift](Source/App/Audit.swift) uses the 19 × 19 positive-error pattern for the six-level, 12-bit rule at σ = 60.50942. The FP32 checks in both runs gave 2.000694 codes of error at 12 bits and 1.999320 at 13 bits using those same six positions. The seven-level 12-bit reference gave 0.882591. The CPU double model predicts 2.000716 and 1.999322 for six levels. This is an illustration of one witness. The proof across all possible knot sets is in the [rounding checks](../../precision/continuous). On FP16 both six-level modes were below two for this particular witness. The small numerical margin makes it unsafe to extrapolate the exact guarantee to FP16.

The two saved photos compare seven at 12 bits against six at 13 bits, using a matched pose and FP32 grids. The maximum absolute difference was one byte value per RGB channel. 93.90% of pixels at ×32 and 94.62% at ×8 matched exactly. These are comparisons between implementations on one pose. They do not establish a perceptual threshold.

## Timing and allocation protocol

* [Measure.swift](Source/App/Measure.swift) alternates the stack build order ABBA across matched pairs. Full frames use all six permutations of 12/7, 13/6 and 13/7. The second job reverses the configurations, stage order and slot order. Each method receives the same pose. There is a single outstanding benchmark command buffer, with no presented drawable, attached debugger or screen recording.
* Each sample subtracts [gpuStartTime](https://developer.apple.com/documentation/metal/mtlcommandbuffer/gpustarttime) from [gpuEndTime](https://developer.apple.com/documentation/metal/mtlcommandbuffer/gpuendtime) after successful completion. Build-only commands batch both compute passes on the prepared input 24 times for ×32, 3 times for 4K ×8, 6 times for 1080p ×8, once for ×4. Reuse of input and output resources can affect cache behavior. The CSV records the batch count and time per build. Full pipeline times a single changing frame per command buffer. Build and full results are independent measurements.
* [Engine.swift](Source/App/Engine.swift) asks each Metal texture for its [allocatedSize](https://developer.apple.com/documentation/metal/mtlresource/allocatedsize), including alignment. One private 2D array holds the stored images and one equal-depth array holds the horizontal intermediate. A renderer that reuses a single temporary texture could save less scratch memory. Source, common grid and output are unchanged. The benchmark keeps both alternatives resident to avoid timing allocation. The memory comparison counts one configuration at a time, as in the single-mode preview. It measures texture allocations, excluding assets, driver overhead, swapchain and application state. It is not a process footprint measurement.
* [analyze.py](analyze.py) checks all 5,760 recorded command timings and computes medians, p95, median paired difference, win fractions and 95% percentile bootstrap intervals. The interval resamples 12-pose blocks 4,000 times, keeping methods paired and sessions stratified. Intervals describe these short runs only. [render.py](render.py) independently checks the knots, reference response, actual integer interpolation steps, and all 8,294,400 pixels in each pair of exported frames. The raw quality CSV fields are case, changed pixels, pixels, peak byte difference, mean absolute channel difference and RMS difference.
* The private Firebase records are [forward](https://console.firebase.google.com/project/hyperblur-bench-2026/testlab/histories/bh.15882ae86f749a0b/matrices/5266638105940621179) and [reverse](https://console.firebase.google.com/project/hyperblur-bench-2026/testlab/histories/bh.15882ae86f749a0b/matrices/7971522183990102424). Billing totals were not measured. The raw output is included locally.

## Reproduce

Use a fresh writable copy. Run the following from this directory with Python, NumPy and Pillow. The last command also needs Playwright and Chrome.

    python3 analyze.py
    python3 render.py
    python3 tests/offline.py

For native builds use ./build.sh mac or ./build.sh ios. The latter is a compile-only build without signing. To run the offscreen Mac protocol, launch the executable inside the Mac app with LAB_RESULTS set to a fresh absolute directory. Set LAB_REVERSE=1 for the second order. Mac recordings and simulator results are separate from the included physical-device data.

For a fresh cloud replication, use a separate writable copy with an empty Results folder, a local Apple Development signing identity and an authorized Firebase project. The following commands submit physical tests and can consume quota or incur charges.

    export LAB_BUILD="$(mktemp -d)"
    ./phone.sh YOUR_PROJECT forward
    ./fetch.sh forward
    ./phone.sh YOUR_PROJECT reverse
    ./fetch.sh reverse

The game-loop target uses the [Firebase custom results directory](https://firebase.google.com/docs/test-lab/ios/run-game-loop-test). The first job exported the ×32 PNG pair. For the second job only the still-export selection and order flag changed. The delivered sources implement both selections. The final interactive UI also guards missing simulator allocation data. No numerical kernels were changed between runs. Existing HyperBlur demo assets and the project template were taken from Selective Focus. The bundled software license is in Source/LICENSE.
