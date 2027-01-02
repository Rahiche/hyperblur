# HyperBlurMetal

Use the [current Swift package](../native/HyperBlurMetal/README.md) for Apple renderers that already have a Metal texture. It supports a uniform blur, a movable focus band and an arbitrary blur mask. The [0.1.0 release](HyperBlurMetal-0.1.0-checks.md) provides uniform blur only.

## Choose an implementation

| Use case | Code | Measurements |
|---|---|---|
| One full-size blurred texture | [HyperBlur.Plan](../native/HyperBlurMetal/Sources/HyperBlurMetal/HyperBlur.swift) | [Metal Lab on M3](../apps/metal_lab/results/Measurements.md) · [Single blur on iPhone](HyperBlur%20Findings/Single%20blur/README.md) |
| A 4K image with varying focus | [VariablePlan](../native/HyperBlurMetal/Sources/HyperBlurMetal/VariableBlur.swift) | [Optimized MPS comparison](../native/HyperBlurMetal/Bench/README.md) · [Earlier full-size preview](Selective%20Focus/README.md) |
| Several animated materials sharing one background | [Fold II](../benchmarks/fold/README.md) | [Motion](../benchmarks/fold/study/README.md) · [Storage](../benchmarks/fold/systems/README.md) · [Sustained UI](../benchmarks/fold/layers/RESULTS.md) |
| Motion stability on fine detail | [Smooth](../native/metal/Smooth/README.md) · [Weave Live](../benchmarks/weave/LIVE.md) | [4K GPU results](../benchmarks/research/gaussian/gpu_motion4k/README.md) · [Moving patterns](motion-viewer/index.html) |
| Flutter | [Apple texture bridge](../packages/hyperblur_metal/README.md) · [Portable Flutter API](../doc/USAGE.md) · [Video](../packages/hyperblur_video_player/README.md) | [Framework patch and tests](HyperBlur%20Findings/Flutter/README.md) · [Decoder measurements](../benchmarks/results/video-playback) |

The Apple package and Flutter bridge have separate APIs. Fold, Smooth and the framework patch are experimental. The canvas tests favored Flutter's own blur in some cases. In the M1 iPad layers test, most of the gain came from sharing the work. The same-session advantage over optimized HyperBlur was 4.4%. The power data do not establish battery savings.

## Run locally

From the repository root on an Apple silicon Mac with Xcode and the Metal compiler installed, run `make test-metal`. Open the [current focus app](../native/HyperBlurMetal/Examples/Glass/SelectiveFocus.xcodeproj) in Xcode for the variable blur demo. To build a standalone comparison, run `bash apps/blur_studio/build.sh` or `bash apps/metal_lab/build.sh`. [Fold instructions](../benchmarks/fold/README.md) distinguish Mac runs from signed iPad builds.

The directory shortcuts `library`, `MetalLab`, `studio`, `fold`, `smooth`, `flutter` and `weave` point to the working sources. The canonical paths in the table work even on checkouts without symlink support.

## Demonstrations and archives

- [Glass Harbor](Glass%20Harbor/Results.md) pairs recordings with GPU measurements and the source used for the film demo. [Light Run](Glass%20Harbor%20120/Pacing.html) measures frame pacing. [Stress](Glass%20Harbor%20Stress/README.md) uses many independent blur strengths. [Display explorer](HyperBlur%20Findings/Display.html) compares presentation timestamps.
- [Selective Focus](Selective%20Focus/Results.html) includes matched pictures and presentation results. [Original timing logs](../native/HyperBlurMetal/Bench/Results) cover the later offscreen GPU study.
- [Captures](captures) holds Weave iterations, device trials, Flutter samples, Harbor measurements, motion checks and frame exports. Benchmark reports under [benchmarks](../benchmarks) define which trials entered each conclusion.
- [Versioned Swift sources](HyperBlurMetal) and the [Metal Lab](../apps/metal_lab/README.md) include build instructions. The [film credits](Glass%20Harbor/FilmCredits.md) go with the demo footage.
