# Sustained UI results on the M1 iPad Pro

**What to ship for evaluation.** Give the compositor a way to request several materials from a single background. Share the expensive reduction, produce only the necessary filter grid regions and evaluate the final expansion inside the panel compositor. Keep the single-scratch encoder for callers that need a complete blurred image. The strongest competitor can adopt the same scheduling ideas. The large gain here comes mainly from integration.

[How to reproduce and interpret the measurements](README.md) · [Saved device records](results) · [Analysis](report.py)

## GPU time

Three overlapping, moving materials at σ32, 48 and 72. Native 2732 × 2048, BGRA8, 60 Hz request. Two separate sustained sessions cover 28,800 submitted frames over eight minutes. Each row aggregates two 40-second blocks of 2,400 frames each. GPU time includes the moving source and final composite. Thermal state was nominal throughout.

| Session | Implementation | Median ms | p95 ms |
|---|---|---:|---:|
| 1 | Same UI with blur disabled | 2.572 | 2.586 |
| 1 | HyperBlurMetal, three original API calls | 6.160 | 6.395 |
| 1 | HyperBlurMetal with shared reduction and direct sampling | 3.566 | 3.650 |
| 1 | Fold II with shared reduction and direct sampling | 3.558 | 3.598 |
| 2 | HyperBlurMetal shared, in-place composite | 3.123 | 3.222 |
| 2 | Fold II clipped grids, in-place composite | 2.985 | 3.067 |

GPU clocks varied with workload. Prefer comparisons within a session. Session 1 put the two shared implementations within 0.3% on median GPU time. Session 2 compared the strongest adapted HyperBlurMetal implementation against clipped Fold directly, with the same scene, display target and in-place composition. Clipped Fold used 4.4% less median GPU time and 4.8% less p95 time. Compared with the original API from session 1, the median ratio was 2.06×. The comparison with three unmodified API calls spans sessions. It does not show a 2× speed gain for a single blur or against the adapted implementation.

The clipped blocks presented at 59.97 and 59.96 Hz, with no zero timestamps or gaps longer than 25 ms. The in-place HyperBlur blocks had 31 and 7 zero presentation timestamps respectively. Its second block had a 4.234 s submission gap between frames 46 and 47. The cause is unknown. No GPU command was timing that interval. The selected power window started after the gap. Excluding the first 120 frames of every block left medians of 2.984 ms for clipped Fold and 3.122 ms for in-place HyperBlur. Do not infer a difference in frame reliability from this interruption.

Short, synchronous offscreen runs gave different absolute times and rankings. At native size the [tuning run](results/tune.csv) had HyperBlurMetal in-place ahead at 1.652 ms versus 1.711 ms for clipped Fold. At 1080p clipped Fold led 1.209 to 1.245 ms. Frame pacing and the rendering target matter. In the [earlier comparison](results/check.csv), three original HyperBlurMetal calls were faster than three calls to compact Fold I, ordinary Fold II or the single-scratch variant at both sizes.

## GPU bandwidth

A separate 30-second Instruments recording used the Game Performance Overview template and Metal GPU Counters instrument. [Read and write rates](results/bandwidth.csv) are arithmetic means over hardware samples within the retained bins. The counters cover the GPU and are sampled during activity. They are not elapsed-time averages or per-frame byte counts.

| Implementation | Samples | GPU read GB/s | GPU write GB/s |
|---|---:|---:|---:|
| Blur disabled | 5,412 | 3.762 | 6.555 |
| Original HyperBlurMetal ×3 | 17,245 | 11.061 | 11.233 |
| HyperBlurMetal shared | 12,397 | 7.029 | 6.320 |
| Fold II shared | 12,511 | 6.997 | 6.606 |
| HyperBlurMetal shared, in-place | 6,098 | 5.744 | 4.991 |
| Fold II clipped, in-place | 12,486 | 5.505 | 4.915 |

Compared with three original calls, clipped Fold's summed sampled rate was 53% lower. Compared with the in-place HyperBlurMetal path it was about 3% lower. The latter had only one retained block. Repeat under controlled conditions before treating this small difference as robust.

## Whole-device energy

The iPad was charging. We measured system-load telemetry over USB, checked against input power minus battery charging, and integrated each fully contained 20-second interval. The [measurement notes](README.md) describe the inferred units and limitations. These figures include the screen and unrelated system activity. Two intervals per method give little statistical power.

| Session | Implementation | Joules in first 20 s sample | Joules in second 20 s sample | Mean W |
|---|---|---:|---:|---:|
| 1 | Blur disabled | 125.03 | 124.55 | 6.24 |
| 1 | Original HyperBlurMetal ×3 | 181.33 | 139.92 | 8.03 |
| 1 | HyperBlurMetal shared | 160.53 | 126.74 | 7.18 |
| 1 | Fold II shared | 129.07 | 124.76 | 6.35 |
| 2 | HyperBlurMetal shared, in-place | 158.39 | 126.83 | 7.13 |
| 2 | Fold II clipped, in-place | 142.41 | 152.57 | 7.37 |

The variation between repeats is large. The data do not establish a battery-life benefit. In session 2, clipped Fold averaged 3.4% higher system load than optimized HyperBlurMetal. The ordering flipped between repeats. The control from session 1 cannot be subtracted from session 2 to infer app-only energy.

## Image quality and limits

The full-frame comparisons used three poses at each of two resolutions. Clipped Fold matched the full-grid shared Fold composite byte-for-byte on those six frames. Compositing directly from the floating-point grids changed the result by at most one 8-bit level against the full-output implementation, consistent with rounding at a different stage. These are regression checks against the same filter. They do not replace the [Gaussian reference, point and motion tests](../systems/README.md).

This is a custom Metal workload on one iPad. It does not measure Apple’s internal compositor. A useful next test is a matched comparison with per-panel clipping also implemented for HyperBlurMetal, on more GPU generations and with independent power instrumentation. Overlapping panels that require recursively blurred backgrounds cannot share all of this work.
