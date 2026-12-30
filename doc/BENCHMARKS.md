# Reproducing the HyperBlur experiments

[Performance measurements](https://github.com/Rahiche/hyperblur/blob/main/RESULTS.md) · [Raw records](https://github.com/Rahiche/hyperblur/tree/main/benchmarks/results/comparisons) · [Prior audit](https://github.com/Rahiche/hyperblur/blob/main/benchmarks/validation/CHECKS.md)

Clone the repository for these commands. The package archive omits the native labs and research files. Run from the repository root unless indicated. Write reruns to new files to preserve the originals.

## Validate recorded measurements without a GPU

```sh
python3 -B benchmarks/validate.py
python3 -B benchmarks/ports/report.py
python3 -B benchmarks/cpu/summarize.py linux
python3 -B benchmarks/cpu/summarize.py windows
python3 -B benchmarks/frequency.py > /tmp/hyperblur-frequencies.csv
```

Python 3.10 or later, standard library only. Validation enumerates the 16 permutations and all cubic moments with integers. It checks each native sample count, median and nearest-rank p95, the working M3 quality thresholds, the counterexample, and all 44 Flutter cases. The frequency program evaluates the ideal infinite-grid model and reports impulse widths on stderr. The CSV contains coarse RMS error versus dense filtering for complex plane waves. It is separate from the GPU measurements.

## Scrolling and source damage

Run `python3 -B benchmarks/scale/update_report.py` and `python3 -B benchmarks/focus/updates_report.py` to check the proof calculations, measured samples and generated interactive data. See the [Metal](../benchmarks/scale/README.md#motion-with-known-displacement-or-damage), [CPU](../benchmarks/cpu/README.md#known-integer-scrolling) and [live Flutter](../benchmarks/focus/README.md#known-source-damage) protocols. The two scrolling implementations require exact integer translations. The Flutter cache requires trustworthy change bounds.

## Apple Metal

Use macOS with Xcode and the Metal toolchain. Run from `benchmarks/metal` so the relative shader and JPEG paths resolve. The development system used macOS 26.3, Apple M3 and Metal language mode 3.2.

```sh
cd benchmarks/metal
out="$(mktemp -d)"
xcrun -sdk macosx metal -std=metal3.2 -c shaders.metal -o shaders.air
xcrun -sdk macosx metallib shaders.air -o shaders.metallib
clang++ -O3 -std=c++17 -fobjc-arc -framework Foundation -framework Metal \
  -framework MetalPerformanceShaders -framework CoreGraphics \
  -framework ImageIO -framework AppKit verify_final.mm -o verify_final
./verify_final --photos > "$out/photos.txt"
./verify_final --stripes > "$out/metal_stripes.csv"
for i in 1 2 3; do ./verify_final > "$out/m3-$i.txt"; done
echo "$out"
```

The normal run produces 3840×2160 RGBA8 outputs at σ=64. The input is pre-generated once for each of four scene translations. Full, field-only, MPS, compute-copy and blit command buffers are interleaved using seed 1009. Each method has 12 warmups and 60 measured GPU intervals with completion waits. An iteration uses the same source for every method. Changing inputs are reused across iterations. Median uses the two central samples. P95 uses rank 57. Aggregate the three medians and p95s separately by median. Absolute times vary with device state, scheduling and clocks.

* `coverage` uses the complementary permutation, ordinary residual and unpadded borders. `matched` changes only the weights. `guarded` also computes two cells beyond each edge. Other `guard_*` rows use the same weights and guard.
* `ign_phase` replaces the phase schedule with a spatial IGN value. `bit_reverse` omits parity mixing. `grid16` is a regular 4×4 grid of bilinear taps. `ring4` and `ring8` are earlier rotated crosses. `dense` averages all pixels. `box_chain` repeatedly halves with bilinear samples. The suffix `s16` denotes a 16-pixel stride. All other field methods use 32.
* `prepass` stops after residual filtering. `full` adds cubic output. A field-only timing cannot be substituted for full output. The normal reference uses FP32 weights and intermediates, the same source, clamp extension, no cropping and RGB peak 1. PSNR rows are per frame. `max_error` is normalized. The optional photo run resizes Tokyo and Alpine to 4K and only scores quality.
* Stripe CSV labels 1, 2 and 3 denote vertical, horizontal and diagonal one-pixel combs. Label 4 is the repeated quarter-white mask, and 5 is the 128-period counterexample. Intensities are on the 0–255 scale. The 1024² tests exclude 256 pixels on each side.

## NVIDIA CUDA

The recorded run used a Google Cloud Run job with one L4, CUDA 12.4.131 and driver 580.196.07. Any compatible L4 host with the CUDA compiler can run the same standalone program. No cloud account is required to inspect the results.

```sh
cd benchmarks/cuda
nvcc -O3 -arch=sm_89 -std=c++17 coverage_bench.cu -o /tmp/hyperblur-l4
/tmp/hyperblur-l4 > /tmp/hyperblur-l4.txt
```

The L4 program tests the sampler before the matched weights and border refinement. It uses CUDA events and a separate synthetic scene and full-size paired separable RGBA8 reference. `random_phase` uses deterministic IGN. The stripe values are filtered coarse means, not reconstructed pixels. The program uses the same warmup and repeat counts as Metal and reports one run. Check for `BENCH_COMPLETE`. The checked-in log includes the compiler and driver banner.

## Flutter

Use Flutter 3.47.5 for the recorded profile configuration. The benchmark builds a temporary app around `example/lib/benchmark.dart`. Keep its window visible at a consistent size until it exits. It records no user content.

```sh
flutter pub get
(cd example && flutter pub get)
(cd apps/flutter_demo && flutter pub get)
flutter analyze --no-pub
flutter test --no-pub
(cd apps/flutter_demo && flutter test --no-pub)
python3 benchmarks/profile_macos.py /tmp/hyperblur-profile.jsonl
```

The M3 run used profile mode, 1600×1200 physical pixels at DPR 2, σ=32 logical pixels and a moving synthetic scene. Each configuration discards 30 frames and records 90. FrameTiming batches may include transition frames, so warmup is per configuration. The script checks for dimension changes and saves JSON only. `uiUs` and `rasterUs` are stage durations in microseconds. P95 and p99 use ranks 86 and 90. They do not measure GPU intervals or display deadlines.

The modes cover separate and grouped backdrop filters, a second copy of the animated scene under a single clipped ImageFiltered widget, individual cards in all four tiers, and two batched modes. `batch` uses an oversampled scope. `coverage` uses a full-size capture and the new balanced sampler. `dense` means the legacy exact tier. Overlap uses closer centers and omits the grouped filter. Compare visual semantics and total covered area before interpreting timing differences.

## Historical experiments

The earlier device logs directly under `benchmarks/results`, the standalone macOS demo, the Android and iOS showcase apps, legacy CUDA main, and the other Metal harnesses exercise different methods or protocols. They are not inputs to the updated implementation tables. The historical reproduction guide extracts commit `e6255619ad9223e720b7356070129715821a7b85`. The supplementary Metal suite now advances temporal history and no longer predicts card timings by multiplication. Its scenarios use other references and crops. The old videos retain historical on-screen counters.

The current work has no controlled mobile power or presentation trace. To extend the results, record actual frame presentation and energy over repeated sustained runs on each phone, include thermal state and capture stride, and score the same content against a reference. The mobile projects can be built without making any claims about their runtime behavior.

## Layout and reconstruction follow-up

Run the numerical checks with Python 3.10 or later. The CPU implementation and error analysis have [separate instructions](https://github.com/Rahiche/hyperblur/tree/main/benchmarks/cpu). The phase study uses the same macOS toolchain as the main Metal benchmark.

```sh
python3 -B benchmarks/phase_search.py
python3 -B benchmarks/knots.py
python3 -B benchmarks/phase_report.py
python3 -B benchmarks/profile_macos.py /tmp/flutter-phase.jsonl --phase
cd benchmarks/metal
xcrun -sdk macosx metal -std=metal3.2 -c phase_study.metal -o phase_study.air
xcrun -sdk macosx metallib phase_study.air -o phase_study.metallib
clang++ -O3 -std=c++17 -fobjc-arc -framework Foundation -framework Metal \
  -framework MetalPerformanceShaders -framework CoreGraphics -framework ImageIO \
  -framework AppKit phase_study.mm -o phase_study
for i in 1 2 3; do ./phase_study time "$i" > "/tmp/m3-$i.csv"; done
./phase_study quality > /tmp/quality.csv
./phase_study motion > /tmp/motion.csv
```

The [raw files](https://github.com/Rahiche/hyperblur/tree/main/benchmarks/results/phase) use the names printed by the harness. The original, spectral and shifted reverse rows are `old`, `joint` and `reverse_a`. Suffixes `linear`, `x2`, `x4`, `plain` and `fit` select direct linear, centered cubic caches and aligned half-cell knots without or with correction. An unsuffixed reduction uses direct cubic. The quality reference is the same discrete Gaussian used above. The last two columns compare every RGB pixel with direct spectral cubic. Readback converts UNORM to floats and can report 1.0000075 for a one-code difference.

The motion sweep uses 32 translations per scene. Scenes 0–2 are the moving interface, Tokyo and Alpine. Scenes 3–7 are vertical, horizontal and diagonal combs, slanted stripes and a checkerboard. Scenes 8–10 are masks targeting the original, spectral and reverse layouts. Frame zero has no predecessor and is excluded from temporal RMS. All frames contribute to the spatial second difference. The 36-case Flutter profile uses a DPR 2 display and compares only full-capture batched surfaces.

See the [native particle study](https://github.com/Rahiche/hyperblur/tree/main/benchmarks/live) for real-time macOS app runs and timestamped captures.

## Cross-platform replication

The [export harness](https://github.com/Rahiche/hyperblur/tree/main/benchmarks/ports) builds a single fixture set for the Mac, iOS Simulator, Android and Chrome. Use the documented commands to run the native SwiftUI, Core Image, RenderEffect and Canvas 2D controls and the Flutter pairs. The same directory describes the second L4 study with 100 samples per method. See the [CPU lab](https://github.com/Rahiche/hyperblur/tree/main/benchmarks/cpu) for the Linux and Windows builds and the [raw export records](https://github.com/Rahiche/hyperblur/tree/main/benchmarks/results/ports) for calibration profiles. Physical mobile data here come from Pixel 9 Pro only.

## Live motion and eight blur strengths

[Depth in motion](../benchmarks/focus) includes a full-size moving source, 100 merging droplets, calibrated width and texture probes, a lighting sweep, and paired blur-on and blur-off trials on macOS and two physical Android models. Run `python3 -B benchmarks/focus/report.py` to validate the raw measurements with Python 3.10 or later. The [recordings](https://rahiche.github.io/hyperblur/demos.html?clip=live-depth) are separate from the performance runs.

## Variable blur strength per pixel

The [scale study](../benchmarks/scale) compares a fitted family to unmodified levels with Metal and CUDA and checks the upper and lower bounds with integer arithmetic. The GPU study generates a complete 4K texture from an 8-bit width map. The Flutter API uses per-region widths. The [native samples](../benchmarks/results/scale) exclude UI draw, display and CPU readback costs.

The [motion verifier](../benchmarks/scale/overlap.py) generates the same worst-case bar inputs for the [interactive motion test](https://rahiche.github.io/hyperblur/benchmarks.html#tracking) and the mobile live benchmark. The [five-level controls](../benchmarks/focus#continuous-width-control-experiments) compare calibrated Flutter image filters and HyperBlur on the same dense grid with blur toggled on and off.

The [sparse sampler study](../benchmarks/scale#sparse-permutations-and-local-preparation) includes a discrete minimax certificate, crop equivalence tests, tracked error on translated images, and Metal measurements with identical strip outputs. The [live app protocol](../benchmarks/focus#sparse-and-local-atlas-trials) gives all three device sessions, renderer controls and movement probes. [Compare footprints visually](https://rahiche.github.io/hyperblur/benchmarks.html#sparse).

## Two-dimensional transport and smooth panning

See [native setup](../benchmarks/scale/README.md#independent-damage-and-retained-strip-estimates), [live Flutter setup](../benchmarks/focus/README.md#full-resolution-pans) and the [benchmark guide](../RESULTS.md#720-motion-in-two-dimensions-with-independent-changes). Check the archived results without a GPU or cloud account using Python 3.10 or later.

```sh
python3 -B benchmarks/scale/transport_report.py
python3 -B benchmarks/scale/pan_report.py
python3 -B benchmarks/focus/pan_report.py
```

GPU times include all pixels in the final draw when draw is 1. App timings include the live raster stage. Reading these as interchangeable would overstate the advantage. Compare the [three devices](https://rahiche.github.io/hyperblur/benchmarks.html#transport) and [watch the pan](https://rahiche.github.io/hyperblur/demos.html?clip=skyline-midpoint).

## Full-size layer transitions on Android

The [four-phone comparison](https://rahiche.github.io/hyperblur/benchmarks.html#blend) shows live frame rates, frame gaps, Flutter build and raster stages, and every measured round. The [Flutter harness](../benchmarks/focus/README.md#mobile-breakdown-and-transitions) and [native Android sample](../benchmarks/ports/gles) have different glass shading and timing endpoints. The latter waits for completion of a render pass. Both keep the original layers at full resolution. First-use overhead is reported separately.

Run the following from the project root.

```sh
python3 -B benchmarks/scale/blend_bound.py
python3 -B benchmarks/focus/blend_report.py
python3 -B benchmarks/ports/gles/report.py
```

## Changing backgrounds on Android

The [interactive comparison](https://rahiche.github.io/hyperblur/benchmarks.html#stream) displays individual rounds for a changing Flutter feed and a native Android video renderer. They are separate workloads. The [feed instructions](../benchmarks/focus/README.md#full-resolution-changing-cards) include recording and the [video instructions](../benchmarks/ports/gles/README.md#decoded-video) cover MediaCodec, timing boundaries and the source clip. [Raw JSON](../benchmarks/results/focus) contains every measured frame.

```sh
python3 -B benchmarks/scale/stream_bound.py
python3 -B benchmarks/ports/gles/video/report.py
python3 -B benchmarks/focus/feed_report.py
```

The last command also validates the web data. Add `--write` to regenerate it. Report each phone and session separately. The per-frame times in the native study end at GPU completion and include host work. Flutter's raster duration and app frame intervals answer different questions.

## Changing backgrounds on iPhone

The [live Flutter sessions](../benchmarks/focus/README.md#physical-iphone-runs) include full-size scrolling with occasional edits, one chart changing, and all visible cards regenerated. Compare the raster and total frame-span distributions when app cadence reaches the refresh ceiling. The separate [Metal video sessions](../benchmarks/ports/metal_video) time GPU command buffers for fresh 1080p decoder frames. These exclude decoder acquisition, display and readback. The [interactive chart](https://rahiche.github.io/hyperblur/benchmarks.html#stream) links each session to its own raw data.

Run the following checks from the root. The second command also verifies all Android sessions and the generated chart.

```sh
python3 -B benchmarks/ports/metal_video/report.py benchmarks/results/metal-video/*.json
python3 -B benchmarks/focus/feed_report.py
```

Use the app’s physical dimensions for the feed. The third-generation SE in Test Lab rendered 1334×750 in landscape, although the device catalog listed 1136×640 at the time of the runs. The app dimensions agree with [Apple’s display specifications](https://support.apple.com/en-us/111866).

## Full-frame Flutter workloads on iOS and Android

The [live glass protocol](../benchmarks/focus/README.md#live-glass-on-changing-frames) measures a fully redrawn feed, generated landscapes with cuts and a changing gradient with moving details. It compares dense and sparse reductions, calibrated Flutter filters, tighter drawing bounds and a combined image filter. The [usage guide](USAGE.md#when-the-entire-background-changes-every-frame) shows how to use the same rendering paths in Flutter.

Run `python3 -B benchmarks/focus/feed_report.py` to verify the raw device sessions, rejected orientation controls and [interactive results](https://rahiche.github.io/hyperblur/benchmarks.html#stream). Compare methods within one workload and session. The two generated image workloads include source creation and exclude video decoding.
