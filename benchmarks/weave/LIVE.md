# Weave Live

See the [end-to-end Flutter comparison](IMPELLER.md) for an experimental Apple tile shader that runs on fresh Flutter frames, including final composition and the Core Animation handoff.

**Weave Live finished the animated 4K city and tide frames faster on the GPU than Minimax and Flutter blur on one Apple M3.** The biggest change at a tracked point on the moving fine patterns was 1/255. The old sparse sampler reached 128/255. All three competitors still reached 60 app frames/s in the uninstrumented city run.

The [Metal lab](ARCHITECTURE.md) tests Apple tile shaders, SIMD reductions and two experimental Flutter shaders. It includes a live texture preview and a separate comparison on freshly animated Flutter frames.

Use the [Flutter preview](#reproduce) to drag the divider, switch methods and try **Test flicker**. Select Original to see the failure on the old sampling mask. The default is Weave Live. The preview advances the pattern slowly so the individual steps are easy to see.

```dart
import 'package:hyperblur/weave.dart';

// Initialize once, outside paint. Sigma is in physical source pixels.
final pipe = await HyperBlurWeave.live(sigma: 64);

// In paint, with the latest ui.Image at pixel scale
pipe.drawLive(canvas, source);

// Dispose the pipeline on shutdown. The caller owns each source image.
pipe.dispose();
```

At identity transform with the full image visible, Impeller can run both filters and expand the result on one paint. Transforms, partial clips and renderers without shader image filters use the field path. For several panels, call `pipe.processImage(source)` once and reuse `field.draw(canvas, destination)` under different clips. Dispose the field when done. The package uses filtered runtime shader samplers and can throw `UnsupportedError` on older engines.

## Live results

Flutter 3.47.5, macOS profile, Impeller Metal, physical pixels, opaque SDR. All times are milliseconds. Each method receives the same animated full-size source at the same pose. A new source and a new blur are rendered for every timed frame except in the explicitly labeled preloaded run. The controls are the existing Minimax reduction with one atlas level and `ImageFilter.blur` with clamp borders. Clear draws only the source.

| Time for the 3840×2160 city | Weave Live | Minimax | Flutter | Clear |
|---|---:|---:|---:|---:|
| First GPU start to last GPU finish | **14.682** | 15.042 | 14.887 | 14.806 |
| Flutter build start to last GPU finish | **15.714** | 15.918 | 15.802 | 15.787 |
| GPU time remaining once the source finished | **1.173** | 1.557 | 1.379 | 1.262 |
| Flutter raster stage | 2.644 | **2.090** | 3.201 | 2.981 |
| Flutter build start to raster finish | 4.402 | 4.162 | 3.970 | 3.664 |

The city saved **0.360 ms vs Minimax and 0.205 ms vs Flutter** across the whole GPU frame. Weave won 172 and 151 of the 214 matched four-frame blocks respectively. From source completion it won all 214 against both. That interval includes expansion and final drawing. Clear draws a full-resolution image while Weave expands a tiny grid. Subtracting Clear would give a misleading negative filter cost.

**The CPU measurements tell a different story.** Flutter can submit snapshots before the measured raster stage starts. Minimax still led on raster duration in the city. Without the Metal probe, the sequential city run reported 3.167 ms for Weave, 2.377 for Minimax and 3.683 for Flutter. The GPU measurements include queueing between command buffers. Neither metric measures physical display latency or energy.

| Other whole GPU frames | Weave Live | Minimax | Flutter | Weave wins vs Minimax / Flutter |
|---|---:|---:|---:|---:|
| Animated tide, 4K | **14.607** | 14.911 | 14.879 | 54 / 46 of 72 |
| Animated city, 1080p | 4.172 | 4.392 | 4.179 | 58 / 45 of 71 |
| Preloaded city frames, 4K | 2.502 | 3.073 | **2.350** | 72 / 34 of 72 |

Treat 1080p as a tie with Flutter. When rotating through 12 preloaded GPU images and recomputing the blur, Flutter had the shortest GPU span. That test excludes source rendering and mip creation. Device clocks, other work, source complexity and renderer scheduling affect all of these results. Only the 4K city used three independent launches. No phone claim follows from this Mac.

## Coverage and quality

The original Weave can miss all lit pixels in a translated two-dimensional pattern. [The new shader](../../shaders/hyperblur_weave_area.frag) averages every 32×32 tile before applying the [same corner filter](../../shaders/hyperblur_weave_filter.frag). There is no history, frame reuse or random jitter.

* When both dimensions divide evenly by 16 and level 4 exists, one bilinear read where four 16×16 averages meet covers a whole tile. The level is explicit. The Flutter snapshot already has the pyramid in the tested configuration.
* When both dimensions divide evenly by 8, level 3 can cover the same tile with four reads. This handles 1920×1080. Choosing level 5 directly on an uneven mip chain produced a 15-code jump in development.
* Other dimensions, missing levels, partial tiles and backends without explicit level selection use 256 bilinear reads covering disjoint 2×2 footprints. The guard tiles repeat the edge pixels of the source. Use `HyperBlurWeave.live(useMipmaps: false)` for the base-level path if the source mip contents are uncertain.
* The residual filter uses explicit texel centers for the automatic Impeller sampler. An outer matrix expands by 32 and moves the first knot at 6.5 texels to the origin. This avoids a separate Dart snapshot of the blur on the direct path. A separate two-axis trial cost more GPU time and missed the peak-error threshold.

At σ64 the measured 10–90% step widths were 162 pixels for Weave and Flutter and 158 for Minimax. The nominal Flutter setting on this engine was 110.86 after calibration. The six stills include a hard step, three rendered scenes and two native 1376×768 photos. Each RGB pixel was compared with the same clamped Gaussian in encoded space, truncated at 4σ. The table gives the worst result per column for the 4K suite. Lower errors are better.

| Method | Min PSNR (dB) | Peak error /255 | Thin-line error /255 | Largest tracked step /255 |
|---|---:|---:|---:|---:|
| Weave Live | 48.89 | 6.20 | 1 | 1 |
| Full area | 49.11 | 6.20 | 0 | 1 |
| Original compact Weave | 44.03 | 7.45 | 1 | 128 |
| Minimax | 47.27 | 8.24 | 0 | 128 |
| Flutter | 41.69 | 16.92 | 24 | 32 |

[Moving patterns](probe.frag) included both sparse sampling masks panned horizontally and vertically, one-pixel lines every 31 or 32 pixels, 3×5 and single-pixel checks, and two diagonal patterns. The [test](fine.dart) follows interior points spaced eight pixels apart through 32 integer shifts. It reads Flutter output pixels separately from timing. Weave Live stayed within **one code per step** across 720p, 1080p and 4K. The original Weave mask stayed at 8 in Weave Live. Repeated 8-bit mip averaging can shift brightness slightly, for example from 48 to 51 on the first diagonal. Subpixel motion, every possible texture and perceptual flicker were not exhaustively tested.

At σ64 all three sizes passed the project thresholds of 40 dB, 8 peak codes and 2 thin-line codes. At σ48 the Tokyo photo reached 8.09 codes. Prefer 64 for this path.

## How timing works

[The runner](paired.dart) warms each method for 20 frames. For each group it shuffles methods, gives every method the same five successive poses, and drops the first frame after each switch. Labels are attached at paint using the actual frame number. Each launch requests three rounds of 96 measured frames per method. A summary time is the median of round medians and, for the repeated city, the median across launches. A block win compares medians of the four matching poses. The uninstrumented sequential run uses 24 warm-up frames before each 96-frame trial.

The optional [Metal probe](MetalTiming.swift) wraps the concrete command buffer's commit method in the macOS lab process and adds completion handlers. It is absent from the library and inactive without `--metal`. It records commit, GPU start and GPU end in microseconds, aligned to Flutter's monotonic clock. Instrumentation has overhead. [The reporter](live_report.py) matches commits inside each frame's build-to-raster interval. It measures elapsed spans because command buffers overlap. The extra four submissions compared with the preloaded control are attributed to source creation. The post-source metric therefore depends on this engine's submission order.

The reporter rejects a whole matched block for all methods when a frame has a nonmodal command count. Two of 216 city blocks and one of 72 1080p blocks were excluded. The [raw records](../results/weave/live) retain them. After these runs the logger was updated to wait for outstanding completion callbacks before exporting, so a repeat may have fewer partial final blocks. All methods ran in the same app at the same resolution. The findings describe these workloads and this device.

## Reproduce

From the repository root, verify the archived records with Python 3.10+.

```sh
python3 -B benchmarks/weave/verify_live.py
python3 -B benchmarks/weave/live_report.py benchmarks/results/weave/live/{city,plain,fine-3840}.json.gz
python3 -B benchmarks/weave/report.py benchmarks/results/weave/live/{quality-3840,sigma48}.json.gz
```

With Flutter and Xcode on macOS, build the isolated profile app and close the preview before measuring. The test window requests a full-size backing store and can extend past the screen.

```sh
flutter pub get
flutter test --no-pub test/weave_test.dart
lab=benchmarks/weave/run.py
python3 -B "$lab" build
python3 -B "$lab" play

for seed in 812 204 548; do
  python3 -B "$lab" live --metal --paired --width 3840 --seed "$seed" --name "city-$seed"
done
python3 -B "$lab" live --metal --paired --width 3840 --seed 126 --scene 1 --name tide
python3 -B "$lab" live --metal --paired --width 1920 --seed 201 --name city1080
python3 -B "$lab" live --metal --paired --width 3840 --resident --name pool
python3 -B "$lab" live --width 3840 --name plain
python3 -B benchmarks/weave/live_report.py build/weave/{city-812,city-204,city-548,tide,city1080,pool,plain}
```

For the quality reference install NumPy, SciPy and Pillow as in the [original study](README.md#reproduction).

```sh
for w in 1280 1920 3840; do
  python3 -B "$lab" fine --width "$w" --methods stable,area,weave,minimax,engine
  python3 -B benchmarks/weave/live_report.py "build/weave/fine-$w-64"
  python3 -B "$lab" quality --width "$w" --methods stable,area,weave,minimax,engine
  build/blur-lab/bin/python benchmarks/weave/report.py "build/weave/quality-$w-64"
done
python3 -B "$lab" quality --width 1280 --methods stable,area --sigma 48
build/blur-lab/bin/python benchmarks/weave/report.py build/weave/quality-1280-48
```
