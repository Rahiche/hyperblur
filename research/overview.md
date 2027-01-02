# Performance and quality by workload

**The most useful engineering result is that several effects can share one background.** The renderer can prepare a small version of the source once, keep the blur strengths it needs and draw directly into the areas that use them. Repeating full-size work for every panel is expensive. The storage tests measure how many filtered images are needed when the focus can change later.

## What exists

| Component | State in this project | Best use |
|---|---|---|
| [HyperBlur for Flutter](../doc/USAGE.md) | Version 0.4.0 in the repository, with a [timings by device](../RESULTS.md) | Shared glass, groups of panels, scrolling content, changing backgrounds |
| [Video backend](../packages/hyperblur_video_player/README.md) | In the main checkout. Owns the decoder on Android and iOS | Short, silent, local H.264 backgrounds. Choose the file before player initialization |
| [HyperBlurMetal 0.1.0](../metal/HyperBlurMetal-0.1.0-checks.md) | Separate [Swift release](https://github.com/Rahiche/HyperBlurMetal/releases/tag/0.1.0) recorded in the release checks | Uniform wide blur when a renderer already owns Metal textures |
| [Variable focus](../native/HyperBlurMetal/README.md) | Local Swift package and [demo](../metal/Selective%20Focus/Results.html), outside the 0.1.0 release | Animated tilt-shift bands and arbitrary texture masks |
| [Native CPU library](../native/cpu/README.md) | C++17 library with a C interface, AVX2, NEON and portable paths | Batch processing of decoded pixels, with separate speed and precision modes |
| [Weave Live](../benchmarks/weave/LIVE.md) and [Flutter Metal bridge](../packages/hyperblur_metal/README.md) | Experimental implementations and examples | Test moving patterns or reuse a native Apple texture |
| [Fold II](../benchmarks/fold/README.md) and [Level Lab](levels/Level%20Lab%20120%20-%20iPad/Research/Study.html) | Prototype renderers with device measurements | Evaluate animated blur, temporary storage, shared panels and variable strengths |

## Which numbers matter

### 1. Interactive effects on Apple GPUs

- **Uniform blur.** In the [M3 lab](../metal/MetalLab/results/Measurements.md), HyperBlur used 19.8–28.2% less median GPU time than Apple Metal Performance Shaders (MPS) in the six tested configurations. At 4K and strength 32 it took 0.886 ms against 1.123 ms. The [iPhone 16 Pro run](../metal/HyperBlur%20Findings/Single%20blur/README.md) with 100 bubbles sharing one 1080p blur measured 0.551 vs 0.741 ms. Both presented 119.98 frames/s. This gives the rest of the app about 0.19 ms more GPU time.
- **Variable blur.** In [two iPhone 16 Pro jobs](../native/HyperBlurMetal/Bench/README.md), HyperBlur beat an optimized MPS pyramid on median and p95 GPU duration for all eight comparisons. The confirmation run saved 9.3–17.6%. A six-level 4K tilt-shift took 2.985 vs 3.466 ms. HyperBlur was closer to the Gaussian reference in 23/24 photographic cases and 8/8 patterned cases. MPS won 8/8 sharp edges. The photo cases reused two pictures. Timing excluded decoding and display.
- **Visible differences.** In a [4K preview test](../metal/Selective%20Focus/README.md) with three wide strengths, the original full-size implementations delivered 119.91 vs 109.11 frames/s. The optimized grid and optimized MPS pyramid both reached 119.98. A [separate stress test](../metal/HyperBlur%20Findings/README.md) reached 119.98 vs 100.88 frames/s at 20 independent 1080p strengths on that phone. Both reached 119.98 at 16 strengths. Ordinary glass often needs one.

### 2. What Fold II added on the M1 iPad Pro

| Experiment | Result | Interpretation |
|---|---|---|
| [Animated image and blur strength](../benchmarks/fold/study/README.md) | Fold II 1.024 ms, Smol Gaussian 1.249 ms, Dual Kawase 2.062 ms | Lower GPU time and smaller moving-point shape error than these two Metal ports. Average photo errors for Fold II and Smol were close. |
| [One scratch texture](../benchmarks/fold/systems/README.md) | At native resolution, 864 KiB vs 2,448 KiB for the smallest observable competing live pair | Across 80 blocks, including input and output, median memory savings against each block’s fastest implementation were 5.27%. The low-memory path cost 12.25% more GPU time. MPS internal storage was unknown. |
| [Three overlapping animated panels](../benchmarks/fold/layers/RESULTS.md) | 6.160 ms with three original calls in session 1. In session 2, optimized HyperBlur took 3.123 ms and clipped Fold II took 2.985 ms | The 2.06× ratio spans sessions. The stronger comparison is 4.4% less GPU time in the same session. The optimized control still lacked equivalent clipping. |
| [Whole-device telemetry](checks/layers.txt) | 7.13 W for optimized HyperBlur and 7.37 W for clipped Fold II | Two short samples each while charging, with the order flipping between repeats. Battery savings remain unproven. |

### 3. Flutter, video and motion

The [live widget](../RESULTS.md#737-the-public-flutter-widget) used the same dense blur across the comparison. Moving from individual card snapshots to a shared canvas raised Galaxy A05s app cadence from 14.31 to 34.76 fps and Galaxy A14 from 49.45 to 63.02. With one input image already available, those phones achieved 29.36 and 62.21. The Pixels and iPhones stayed near their refresh ceilings. In separate matched feed controls Flutter’s own filter recovered most of the gain.

[Preparing one video frame early](../RESULTS.md#741-preparing-the-next-frame-before-display) cut the Galaxy A14’s 95th-percentile Flutter frame span from 8.43 to 4.65 ms and from 8.25 to 4.69 ms in a repeat. Pixel 7 median frame spans worsened slightly. Faster replies partly reflect work done before the request.

[Weave Live](../benchmarks/weave/LIVE.md) reduced peak tracked changes on one fine-pattern test from 128 to 1 brightness level. The [specialized M3 layer experiment](../benchmarks/weave/RECONSTRUCTION.md) saved 0.628 ms in matched 4K city blocks and essentially tied at 1080p. Flutter’s built-in blur won several [ordinary canvas tests](../packages/hyperblur_metal/results/m3/REPORT.md) and calibrated [image exports](../README.md#what-we-measured). Start with it for a single ordinary widget.

Other workloads help explain the results. In the [main performance results](../RESULTS.md), restricting work to a strip saved about 60% of dense blur GPU time in one M3 experiment. Reusing previous work during a known integer pan saved about a third, with little evidence of a frame-rate gain on Android. In a two-image reveal, a Galaxy A05s went from 33.0 to 79.4 app frames/s against a matched Flutter grid. Simpler methods that also skipped an intermediate image were about as fast. On an [NVIDIA L4](../benchmarks/results/ports/l4.txt), 4K fitted reconstruction took 0.177 ms vs 0.330 ms for direct cubic and 0.175 ms for plain interpolation. The fit improved agreement with cubic at nearly the cost of plain interpolation.

### 4. CPU performance and fidelity

- [Precise](../benchmarks/results/cpu-precision/README.md) ran **5.40–7.26× as fast as standard ImageJ** for single-thread filtering on one Intel Cascade Lake system. Each of 300 decoded 1344 × 864 photos at five strengths met or beat both ImageJ settings on all four error measures. Native SIMD and Java are different implementations. Some output bytes still differed from ideal rounding.
- [Default](../benchmarks/results/cpu-rematch/README.md) ran 2.46–6.65× as fast as the matched OpenCV paths under the more permissive quality test. It passed the strict ImageJ test on only 9/1,500 pairs. In a [different three-CPU comparison](../benchmarks/results/cpu-dispatch/README.md) against the earlier HyperBlur filter, 1.42–3.06× on decoded pixels became 1.04–1.38× for complete JPEG processing.
- The [M3 controls](../benchmarks/research/gaussian/cpu_controls/README.md) put conventional filters very close to HyperBlur when given the same processing steps. In the [blind motion check](../benchmarks/research/gaussian/motion4k/README.md), one viewer tied the finer version with the Gaussian on three 4K crops. More viewers and scenes would be needed to generalize this perception test.


## What storage costs when focus changes

Imagine moving a focus slider after a renderer has already computed several blurred versions of the same image. How many versions must it keep to answer every request within two brightness levels out of 255?

For the project’s specific **19 × 19 family**, at a point on the common grid before final rounding, **four fixed responses suffice with signed weights**. The resulting ideal filter stays nonnegative. Three continuous scalar measurements cannot meet the tolerance for every real-valued patch. **Six exact target samples are necessary and sufficient for convex blending**, even with weights that adapt to the content. [Accuracy checks](levels/field-checks/README.md) · [Explore the six counterexamples](levels/field-checks/Witnesses.html)

Four fields use one third less field storage at equal precision. Computing fewer fields saves work while reading four at each output pixel costs more than reading two. With the same 1,040-wide grid, the [iPad measurements](levels/Level%20Lab%20120%20-%20iPad/Research/Findings.md) went from 5.376 to 4.444 ms at 1080p and from 8.677 to 8.792 ms at 4K.


The [original five-level result](../RESULTS.md#711-fewer-levels-for-continuous-blur) also has its own assumptions. For the earlier target families and widths of 48–104 pixels, tuning the stored filters together cut the minimum from seven unmodified levels to five fitted levels at two codes of error. The stored filters, allowed weights and target family determine which count applies.
