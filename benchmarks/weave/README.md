# Weave for Flutter

See the [end-to-end Flutter comparison](IMPELLER.md) for an experimental Apple tile shader that runs on fresh Flutter frames, including final composition and the Core Animation handoff.

**For moving images use [Weave Live](LIVE.md).** It covers every source pixel and reuses aligned mipmaps when available. The measurements below describe the original sparse sampler, which remains the default for `HyperBlurWeave.load()`.

The [Metal lab](ARCHITECTURE.md) tests Apple tile shaders, SIMD reductions and two experimental Flutter shaders. It includes a live texture preview and a separate comparison on freshly animated Flutter frames.

An experimental wide blur for a full-resolution SDR image. Use it on known artwork when several frosted panels can share one blur width. It has no history, no full-screen reconstruction shader and no dependency on a native plugin.

```dart
import 'package:hyperblur/weave.dart';

final pipe = await HyperBlurWeave.load(sigma: 64, combine: true); // physical pixels
// For each new source
final field = pipe.processImage(source);
canvas.save();
canvas.clipRRect(panel);
field.draw(canvas, fullBackgroundRect);
canvas.restore();
// Keep the field while the source stays unchanged. The caller owns source.
field.dispose();
// On shutdown
pipe.dispose();
```

Use a full-size destination even for a small panel. The API accepts σ 48–64 and needs filtered runtime shader samplers, tested on Flutter 3.47.5. Older engines can throw UnsupportedError. For arbitrary patterns, text or small highlights, prefer HyperBlurAtlasPipeline with dense and bilinearReduction enabled. Weave uses premultiplied, encoded channels and clamps at the border.

With `combine: true`, Impeller runs the custom filter on the reduction paint and keeps one padded snapshot. Other engines use two snapshots. Check `pipe.combined` at runtime. Omitting the flag requests the compact version with two snapshots. Both have two GPU stages. Neither makes a fresh full-size copy for each panel.

## Combined path on Impeller

On one Apple M3 running Flutter 3.47.5 in profile mode with Metal, **combined Weave prepared the cheapest reusable blur of the nine field methods tested**. At σ 64, it won all 156 matched batches in three launches. Its session medians were 0.387, 0.372 and 0.386 ms per 4K input. The median of those medians was 22% below the next cheapest method, a linear resize that missed the image targets. Compared to dense, both methods passed the quality checks and combined Weave saved 72% of preparation time.

| Method | Field (ms) | Full RGBA export (ms) | Live raster (ms) |
|---|---:|---:|---:|
| **Weave combined** | **0.386** | 7.877 | 3.02 |
| Weave compact | 0.688 | 8.169 | 1.52 |
| Linear | 0.497 | 7.968 | — |
| Fused | 0.569 | 8.091 | — |
| Small | 0.599 | 8.037 | — |
| Twin | 0.759 | 8.263 | — |
| Eight | 0.997 | 8.425 | — |
| Minimax | 1.005 | 8.476 | 1.35 |
| Dense | 1.371 | 8.832 | 5.30 |
| Flutter engine | — | 7.883 | 1.60 |

Field and export times are medians of three session medians. The 0.006 ms gap to Flutter on export is effectively a tie. Weave won 81 of 144 corresponding exports. Live raster is the median of four round medians. **Minimax won live raster** and all six live cases, including clear, reached about 60 app frames/s. Clear itself took 2.59 ms. Use the combined version when the reusable field is the bottleneck. Measure whole frames before choosing it for a live scene.

The 4K scenes and native photos at σ 64 scored at least 43.96 dB, with a maximum channel error of 7.45/255 and worst comb error of 1/255. At σ 48, the peak rose to 9.54 on the Tokyo photo. The quality and speed tests are separate. Run `python3 -B benchmarks/weave/summary.py` to check the [raw records](../results/weave) and reproduce these aggregates.

Both paths use the same eight source lookups. The compact version uses 24 bilinear reads to filter the coarse grid. The combined version explicitly reads 96 texel centers to evaluate the same weights. This distinction matters. A trial relying on interpolation of the automatically supplied image filter input produced flat steps and a 40-code peak error on the edge. With explicit interpolation, the edge output matched the compact version byte for byte. In the 4K session the mean absolute difference between paths was at most 0.227 codes per RGBA channel per image, including alpha, with a maximum difference of 6. The combined version passed all three quality targets at σ 64.

The 4K combined output retains 132×80 texels instead of 121×69. The reduced snapshot includes the six guard tiles on each side. The draw maps the texel centered at (6.5,6.5) to source (0,0). Removing one explicit snapshot gave the largest throughput improvement even with more lookups on this tiny grid. The timing experiment changes both the sampling and the snapshot schedule, so those effects cannot be separated.

## Compact path and earlier comparisons

On an Apple M3 with Flutter 3.47.5 in macOS profile mode, **compact Weave was the cheapest reusable field that met the project's three quality targets** in the earlier comparison at σ 64. Dense also passed. Each of the three cheaper field paths missed the peak-error target. Weave beat dense, Minimax and the older eight-read sampler in all 60 corresponding field batches. These results apply to this device, renderer and workload.

The first four test images were 3840×2160. The other two were native 1376×768 photos. Quality columns give the worst score across all six and the maximum comb error on a separate motion probe. Times are medians in milliseconds. Lower is better except for PSNR.

| Method | Field | Live raster | Export | Min PSNR (dB) | Peak error | Comb error |
|---|---:|---:|---:|---:|---:|---:|
| **Weave** | **0.654** | 2.397 | 8.219 | 44.0 | 7.45 | 1 |
| Dense | 1.290 | 5.277 | 8.810 | 48.4 | 7.9 | 0 |
| Minimax | 0.952 | 1.719 | 8.469 | 47.3 | 8.2 | 0 |
| Eight | 0.943 | 2.347 | 8.466 | 44.6 | 7.9 | 6 |
| Fused | 0.539 | 3.316 | 8.079 | 39.8 | 12.5 | 2 |
| Twin | 0.717 | 2.138 | 8.288 | 42.2 | 10.0 | 1 |
| Small | 0.568 | 3.135 | 8.059 | 41.4 | 28.6 | 1 |
| Linear | 0.476 | 2.302 | 7.997 | 29.2 | 87.4 | 120 |
| Flutter engine | — | 3.274 | 7.958 | 41.7 | 16.9 | 24 |

All live methods reached about 60 app frames per second. Clear took 2.240 ms of median raster time. The three Weave rounds ranged from 1.532 to 3.328 ms. A difference between two live medians cannot isolate filter cost. Minimax won the live raster comparison in this session, and the engine won export. A 4K result from one Mac does not establish a phone speedup.

Two further 40-batch sessions gave 0.671 and 0.672 ms for Weave, 0.984 and 0.983 for Minimax, and 1.331 and 1.333 for dense. The longer four-round live check gave 2.524 ms for Weave, 1.927 for the engine, 1.498 for Minimax and 5.354 for dense. The engine and Weave switched order between sessions.

### What changed during iteration

1. **First layout.** Eight complementary reads, followed by a full 36-read filter centered on corners. The 1280×720 checker motion RMS was 4.885 codes.
2. **Revised layout.** Re-rank permutations for motion. Checker RMS dropped to 2.224 and diagonal RMS rose from 1.295 to 1.695. A first pass at putting the residual blur directly on the reduction paint was faster for fields but missed the quality targets. A second attempt using two composed engine blurs also missed.
3. **Revised filter.** Remove three of nine lookups per quadrant while preserving both marginal distributions. Checker RMS became 2.195 and diagonal RMS 1.652. The reduction in texture instructions is exact. The change from 0.685 to 0.654 ms for preparation came from different sessions and cannot be attributed to this change alone.

With the compact version at σ 64, the development scenes passed at 720p, 1080p and 4K. On the 4K motion probes Weave beat Minimax on checks (2.186 vs 2.454) and lost on diagonals (1.630 vs 1.116). Dense was stable on both. At σ 48 the 720p city and native Tokyo photo exceeded the peak budget at 8.43 and 10.22 codes. All six still exceeded 40 dB. Prefer σ 64 for this path.

## Construction

For each 32×32 input tile, group the pixels into 16×16 disjoint 2×2 footprints. Take **eight** bilinear samples, one from each group of two footprint columns and one from each group of two footprint rows. Choosing complementary columns in adjacent tile rows and complementary rows in adjacent tile columns makes horizontal and vertical detail a special case.

The [shader](../../shaders/hyperblur_weave.frag) and [integer test](../../test/weave_test.dart) specify the permutation. Given tile (x, y) and group i from 0 to 7, the row group j is the ith entry of [0, 6, 4, 7, 1, 5, 2, 3] XOR a three-bit shift. The shift is the XOR of 3, 2, 5, 3 and 7 selected by the low bits of x, y, x >> 1, x >> 2 and y >> 1 respectively. Within each pair of columns use the low bit of i XOR y XOR (2 >> floor(i/2)). Exchange i for j and y for x for the row. Over 8×4 tiles, each footprint is selected once in local coordinates. This is a coverage count. A Gaussian gives different weights to different tiles.

**Why corners matter.** For an input depending only on x, each tile column gets a mean plus an error that alternates in sign down the column. Place output knots at tile corners. Reflection about a knot maps tile index j to −1−j, flipping parity. Any filter symmetric in y cancels that alternating error. The same argument works for vertical detail and their sum. Keep generating the alternating pattern through six guard tiles on each edge, clamping the source coordinates first. In exact arithmetic this reproduces the corresponding dense box reduction followed by the same filter on this class of inputs. Rounding, bilinear sampling precision and the approximation to a Gaussian still matter.

**Filter cost.** In tile units the nominal residual variance is σ²/1024 − 1/4, accounting for the continuous box and linear reconstruction averaged over position. Fit six positive half-axis weights at distances 0.5 to 5.5 by bisection on the exponent of a truncated Gaussian. The six weights sum to 1/2. Pair consecutive weights using their weighted mean position as a bilinear offset, giving masses a, b and c. The original product filter uses nine lookups in each quadrant. The [revised filter](../../shaders/hyperblur_weave_filter.frag) uses the following symmetric table.

| y / x | Near | Middle | Far |
|---|---:|---:|---:|
| Near | a² − c(b+c) | ab | c/2 |
| Middle | ab | b(b+c) | 0 |
| Far | c/2 | 0 | 0 |

Every row and column has the same sum as the original outer product. The offsets are unchanged, so the one-dimensional profiles survive. The joint response changes. Six groups of four lookups cover 96 integer taps in one pass. The last draw uses hardware bilinear expansion. At 3840×2160 the first pass covers 132×80 tiles and the second covers 121×69 corners.

**Two narrow cost bounds at σ 64.** Covering all 16 local footprint columns across two successive tile rows requires at least eight reads per tile at a fixed count. The construction attains eight. For the second pass, fix the nine paired positions and reflect each selected position on both axes. Require the original marginals and maximum absolute change in any quadrant coefficient at most d = c(b+c), the largest change in the table. Here a ≈ 0.349965, b ≈ 0.131582, c ≈ 0.018453 and d ≈ 0.002769. All four entries of the inner 2×2 must remain because the smallest is b² ≈ 0.017314. With just one more entry the only way to supply both far marginals is to put c/2 at far–far. That changes the coefficient by c/2 − c² ≈ 0.008886, exceeding d. Six entries therefore suffice and are necessary under these restrictions. This coefficient test does not bound perceptual error or rule out a different filter design.

Prior work includes [sparse bilinear image filters](https://www.graphics.rwth-aachen.de/publication/03312/), [Kawase and optimized Gaussian blur](https://www.intel.com/content/www/us/en/developer/articles/technical/an-investigation-of-fast-real-time-gpu-based-image-blur-algorithms.html) and [HyperBlur's previous complementary samplers](../../RESULTS.md). The idea tested here couples complementary half-coverage across adjacent tiles with corner-centered reflection and a six-entry quadrant.

**Failure case.** Color just the locations sampled by Weave white, leaving the others black. A two-pixel horizontal shift moves every white footprint off its sampled row position, even across tile boundaries. The Flutter unit test verifies a near-full-scale change at the center. Avoid using this on uncontrolled content.

## Reproduction

From the repository root, with Flutter 3.47.5, Xcode and Python 3.10+. The builder stages the package in ~/Library/Caches/HyperBlur/hb_weave_live. Rebuild after a source change. The lab does not require a network service.

```sh
flutter pub get
flutter test --no-pub test/weave_test.dart
python3 -B benchmarks/weave/run.py build
python3 -B benchmarks/weave/run.py play --methods joined,weave,engine,dense,minimax
```

Drag the white divider to compare the moving input to the selected blur. Close the preview before measurement. Run each study separately with the window visible. Profile logs and Flutter-rendered PNGs go into build/weave. The live run requests a 3840×2160 backing store, which can extend past the display.

```sh
python3 -B benchmarks/weave/run.py quality --width 1280
python3 -B benchmarks/weave/run.py quality --width 1280 --sigma 48 --methods weave,eight,minimax,dense,engine
python3 -B benchmarks/weave/run.py quality --width 1920 --methods weave,eight,minimax,dense,engine
python3 -B benchmarks/weave/run.py quality --width 3840
python3 -B benchmarks/weave/run.py live --width 3840 --samples 96 --repeat 3 --methods weave,minimax,eight,dense,engine,fused,twin,small,linear,clear
python3 -B benchmarks/weave/run.py live --width 3840 --samples 160 --repeat 4 --methods weave,engine,minimax,dense --name check-live
python3 -B benchmarks/weave/run.py export --width 3840 --samples 48
python3 -B benchmarks/weave/run.py fields --width 3840 --samples 60
python3 -m venv build/blur-lab
build/blur-lab/bin/pip install numpy scipy pillow
build/blur-lab/bin/python benchmarks/weave/report.py build/weave/{quality-1280-64,quality-1280-48,quality-1920-64,quality-3840-64,live-3840-64,export-3840-64,fields-3840-64}
```

Read the [archived measurements](../results/weave) without third-party dependencies with `python3 -B benchmarks/weave/report.py benchmarks/results/weave/*.json`. For the early designs, pass `--revision first` or `--revision square` to the build command and use `--name` when measuring to keep separate runs. The historical fused control used six multiplicative calibration steps before the final sweep. Rebuild without the flag to restore the current version.

For the Impeller follow-up use the current build. The raw records call the combined path `joined` and the compact path `weave`. The fused and twin methods use different engine filters and are controls.

```sh
python3 -B benchmarks/weave/run.py fields --width 3840 --samples 60 --methods joined,weave,eight,minimax,dense,small,linear,fused,twin --name joined-fields
python3 -B benchmarks/weave/run.py export --width 3840 --samples 48 --methods joined,weave,minimax,dense,linear,engine,fused,small,twin,eight --name joined-export
python3 -B benchmarks/weave/run.py live --width 3840 --samples 120 --repeat 4 --methods joined,engine,minimax,dense,weave,clear --name joined-live
python3 -B benchmarks/weave/run.py quality --width 3840 --methods weave,joined --name joined-quality
build/blur-lab/bin/python benchmarks/weave/report.py build/weave/joined-{quality,live,export,fields}
build/blur-lab/bin/python benchmarks/weave/compare.py build/weave/joined-quality
```

The two repeated field runs used 48 batches each. The other comparisons used the same counts as above. For the smaller quality probes substitute 1920 or 1280 as width. The combined 1280 probe used σ 48.

### Controls and scoring

* **minimax** and **eight** use the package's respective bilinear sparse reductions followed by just one requested level through the two atlas passes. **dense** uses the two-pass 8× then 4× bilinear reduction and the same two atlas passes. All use the same input and σ. No extra blur levels are computed.
* **engine** draws that input with Flutter ImageFilter.blur and clamp borders. **small** and **linear** resize by 8 with medium filtering or by 32 with low filtering, then apply engine blur at the smaller size before expansion.
* **fused** puts an engine blur on the Weave reduction paint. **twin** composes two such blurs with equal nominal variance. These save an explicit Dart snapshot. They still involve engine filtering work. **clear** just draws the current input.
* Calibrate the 10–90% step width on the actual output, counting red codes 26–229 on the center row. The target is 2.563103σ. For engine, small and linear try up to six successive proportional adjustments including the initial setting. For fused and twin sweep factors from 0.90 to 1.50 in steps of 0.02. Stop within one pixel and retain the closest tried. The other filters use their nominal widths. Widths differ slightly, so compare their errors as well.
* Compare all RGB pixels of the native PNGs against a normalized separable Gaussian, radius 4σ, with clamped borders in encoded space. The six inputs are an edge, three full-size procedural scenes at 2.5 seconds and two 1376×768 photographs at their native size. The project targets ≥40 dB PSNR, ≤8/255 peak channel error and ≤2/255 comb error. These are engineering thresholds. No observer study was performed.
* Move a one-pixel line every 32 pixels, 3×5 checks and diagonal stripes horizontally through 32 integer shifts. Follow an interior grid at 8-pixel spacing. Report maximum absolute comb error from 8 and root mean squared differences between consecutive tracked samples in the other channels. These stressors informed development. The 4,096-candidate [search](search.py) ranks periodic leakage with extra weight on the checker and diagonal frequencies. The final pattern was candidate 1807, the second by this score. Photo and scene errors informed the choice among finalists.
* **fields** batches 12 preparations into separate rows of one small readback mosaic, using three resident full-size inputs in rotation. Divide elapsed time by 12. Full-resolution engine blur is excluded because scaling the canvas first would change its work. **export** reads all RGBA bytes of one full-size result. Both shuffle methods per iteration, discard six warm-ups, and include Dart, engine, synchronization and readback costs. These are throughput and latency tests respectively.
* **live** regenerates a moving city at full size every frame and blurs the entire output. A shuffled round measures 96 Flutter frames per method after 24 warm-up frames. Report the median of the three per-round medians and the median of the three nearest-rank p95s. FrameTiming.rasterDuration is a Flutter stage. Neither that duration nor a stopwatch isolates GPU execution, power or display latency.
