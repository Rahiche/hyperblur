# Depth in motion

[Play the native recordings](https://rahiche.github.io/hyperblur/demos.html?clip=live-depth) · [Live measurements](https://rahiche.github.io/hyperblur/benchmarks.html#focus) · [Frame logs](../results/focus) · [Analysis](../../RESULTS.md#79-eight-blur-widths-in-one-texture)

This live Flutter scene uses 50 pairs of droplets with Cassini oval contours, animated reflections and 200 floating points. Each pair merges and separates over a procedural moving city. A pair owns a disjoint rectangular area and a fixed blur width. All methods draw a fresh background at the physical output size, and use that same image for the glass in the current frame. Drag across the macOS app to pull droplets together. The automated runs use the clock without touch input. Recording, calibration and app timing are separate operations.

## Reproduce

Run from the repository root with Python 3.10 or newer. The report checks every shipped session. Builds require Flutter, its platform SDK and a writable build cache. The Mac run used an Apple M3 and Flutter 3.47.5 in profile mode. Keep the app visible and run each test alone. Commands below replace existing measurement files.

```sh
python3 -B benchmarks/focus/report.py
python3 -B benchmarks/focus/build.py
python3 -B benchmarks/focus/run.py play --width 1920
python3 -B benchmarks/focus/run.py bench --width 1920
python3 -B benchmarks/focus/run.py bench --width 3840
python3 -B benchmarks/focus/run.py bench --width 3840 --methods atlas,dense,engine,grid,small --counts 8 --samples 450 --output benchmarks/results/focus/mac-extended.json
python3 -B benchmarks/focus/build.py paired
python3 -B benchmarks/focus/run.py bench --width 3840 --methods atlas,dense,engine,grid,small --counts 8 --samples 200 --repeat 4 --output benchmarks/results/focus/mac-paired.json
python3 -B benchmarks/focus/build.py
python3 -B benchmarks/focus/record.py
python3 -B benchmarks/video/catalog.py
```

The recorder needs FFmpeg with libx264, ffprobe and free scratch space. Every real frame has a timestamp. A 60 Hz playback slot holds the last available image, with the first available image used for the initial slot. There is no interpolation. Capture throughput has no role in the timing tables.

### Physical Android devices

Use an ARM64 release APK. Build and run each suite separately. For the lighting sweep append `stress` to the build command, for the longer comparison append `extended`, and for paired measurements append `paired`. The APK runs automatically. Example Firebase Test Lab invocation for a billable device session with the caller's configured project follows.

```sh
python3 -B benchmarks/focus/build.py android
gcloud firebase test android run --type game-loop --app=build/ports/focus.apk \
  --device=model=caiman,version=35,locale=en,orientation=landscape \
  --scenario-numbers=1 --no-performance-metrics --no-record-video \
  --timeout=7m --num-flaky-test-attempts=0
```

For the Galaxy A14 5G use `model=a14xm,version=34`. The Pixel 9 Pro ran Android 15, the Galaxy Android 14. The baseline and load jobs used a 4-minute timeout. Collect the game-loop JSON file for scenario 1 from each result folder. File stems use `pixel` or `galaxy` with suffixes `-load`, `-extended` or `-paired` for the additional suites. Different sessions can land on different devices of the same model. Check viewport and reported refresh rate before comparing against the archived results.

## What differs

| Key | Preparation and draw |
|---|---|
| atlas | HyperBlur spectral reduction. Two packed separable passes followed by one clipped drawAtlas. |
| dense | Same, with three dense reduction passes covering the whole input. |
| strips | Same filter as atlas with one clip and draw per strength. |
| engine | Draw the original through Flutter ImageFilter.blur once per strength, each clipped to the corresponding shapes. |
| grid | Same dense reduction as dense, same guard, packed layout and single drawAtlas. Flutter image filters replace the two custom filtering passes. |
| small | Resize the source to one eighth per axis with FilterQuality.medium. Pack an image filter per strength and expand through separate clips. |
| backdrop | One Flutter BackdropFilter per strength. A later filter can see the earlier groups as backdrop. This is a different compositing contract. |

Each trial discards 24 Flutter frames then collects a fixed frame count. The order within each round uses a deterministic shuffle. Frame numbers exclude late reports from the previous trial. The one-level run uses σ 64. The eight-level run uses σ from 48 through 104 in steps of eight physical pixels. Short runs take 100 frames, repeated twice on phones and three times on Mac. The extended runs use three rounds of 450. The load sweep adds 0, 2, 4 or 8 full-viewport animated translucent lighting layers with identical code for all four methods. The paired runs measure four adjacent on/off pairs per method, reversing order each round and collecting 200 frames per half. Disabling blur skips blur preparation, clips and filling the shapes. Geometry, background, labels, tint, outlines and highlights continue to animate. The effect cost is the median of within-pair differences of median raster times. GPU back pressure and scheduling can produce noisy or negative differences.

The report uses medians across repetitions. Each repetition contributes its median UI and raster durations, nearest-rank p95 raster duration and p95 totalSpan, and (N−1) divided by elapsed vsync-start time. Long gaps exceed 1.5 reported refresh intervals. A reported refresh rate may differ from actual display scheduling. FrameTiming describes Flutter stages. It cannot isolate GPU execution or measure physical presentation, power or input latency. Animation advances with time, so slower methods cover more of the motion cycle. The short runs are exploratory. Do not pool sessions.

### Untimed probes

Draw eight horizontal strips through each renderer and measure each center scanline's red 10–90% step width. Among up to four engine settings keep the closest to 2.5631σ, then measure again. JSON includes the actual settings, measured widths and every fourth pixel on the final scanline. At one level use the corresponding setting from the eight-strip calibration. A common width does not imply matching kernel shape. Turning off the effect bypasses filtering and needs no separate calibration.

Short and extended suites additionally move two patterns by 0 through 7 integer pixels. Green encodes a vertical one-pixel line every 32 pixels. Blue encodes a 128-period binary mask aligned to the spectral layout. For each channel, translation and strip, average the central 256×8 pixels. Expected means round to 8 and 16 on an 8-bit scale. The report prints the range across strips and translations. These probes target sampling failures. They do not measure perceived quality on natural scenes or cover every offset.

## Fifty independently moving widths

For a separate session, the width of pair i is 76 + 28 sin(1.7πt/4 + 2.4i) pixels at time t in seconds. Filtered methods draw up to two atlas batches through the union clip. Each method retains the same full-size moving source. Each run uses 24 warm-up frames and 240 measured frames, with three shuffled repetitions. During the untimed edge and pattern tests the eight strips request the eight standard widths. The raw `count` of 8 denotes the number of contour groups, which remains fixed even in the clear control. The actual stored widths are in each run's `bank` array.

* `fit4`, `fit5` and `fit7` use [fitted levels](../scale) with full source coverage.
* `log5` and `log7` use direct maximum-entropy filters with logarithmic spacing and full coverage. The meaningful equal-budget comparisons are fit4 against log5 and fit5 against log7.
* `sparse5` uses the five fitted levels with spectral source reduction. The aligned-mask failure still applies.
* `grid` uses the same dense grid, eight calibrated Flutter image filters, then the package's two-draw interpolation with the nominal requested widths. This is a practical control without a certified interpolation bound.
* `clear` keeps contours, moving background, highlights and labels, with the blur preparation, fill and clip skipped. Its cadence estimates what removing blur would buy in this scene.

```sh
python3 -B benchmarks/focus/build.py continuous
python3 -B benchmarks/focus/run.py play --methods fit5 --counts 8
python3 -B benchmarks/focus/run.py bench --width 3840 --counts 8 --methods fit4,log5,fit5,log7,fit7,sparse5,grid,clear --samples 240 --repeat 3 --output benchmarks/results/focus/mac-continuous.json
python3 -B benchmarks/focus/build.py android continuous
```

Run the APK with the same Firebase procedure, saving the logs under each device name with suffix `-continuous`. Rebuild without the `continuous` argument before using the fixed-width recorder.

### Continuous width control experiments

Use Flutter 3.47.5 for these apps. They exercise the runtime shader sampler's filter quality setting. Build each variant before running its commands. The four experiments use full-size inputs. They are separate sessions.

```sh
python3 -B benchmarks/focus/build.py bilinear
python3 -B benchmarks/focus/run.py bench --width 3840 --counts 8 --methods fit5,box5,log7,box7,grid,boxGrid,sparse5,clear --samples 240 --repeat 3 --output benchmarks/results/focus/mac-bilinear.json

python3 -B benchmarks/focus/build.py material
python3 -B benchmarks/focus/run.py bench --width 3840 --counts 8 --methods gpuBox5,box5,gpuBox7,gpuBoxGrid,boxGrid,gpuSparse5,gpuClear,clear --samples 240 --repeat 3 --output benchmarks/results/focus/mac-material.json
python3 -B benchmarks/focus/record.py --material

python3 -B benchmarks/focus/build.py families
python3 -B benchmarks/focus/run.py bench --width 3840 --counts 8 --methods box5,gauss5,engine5,box7,engine7,fit5 --samples 200 --repeat 4 --output benchmarks/results/focus/mac-families.json
python3 -B benchmarks/focus/record.py --families

python3 -B benchmarks/focus/build.py overlap
python3 -B benchmarks/focus/run.py play --methods motion5 --counts 8
python3 -B benchmarks/focus/run.py bench --width 3840 --counts 8 --methods motion5,box5,tent5,clear --samples 240 --repeat 3 --output benchmarks/results/focus/mac-overlap.json
```

For Android add `android` before the study name on each build command. Each APK runs one entire suite in the game loop. Use the Firebase procedure above with a ten-minute timeout for `families`, seven minutes otherwise. Name the result files by device and study as in [the archive](../results/focus). The app records a bank only when the effect is enabled. The JSON field `linear` denotes the reduction path selected by the pipeline. During an off half the pipeline can retain that setting from the previous on half.

* **bilinear** compares `fit5`, `log7` and `grid` to `box5`, `box7` and `boxGrid`. The latter swap 4×4×2 explicit dense reduction for 8×4 with bilinear texture reads. Both paths cover the entire source. Filtering and reconstruction remain unchanged.
* **material** uses a fragment shader in each pair's rectangle for methods starting with `gpu`. It evaluates an implicit Cassini oval and approximates the rim and reflections. Each filtered fragment mixes samples of the shared atlas. Compare `gpuBox5` against `box5` to change drawing alone, and against `gpuBoxGrid` to give Flutter the same shape renderer. The corresponding unfiltered cases are `gpuClear` and `clear`.
* **families** compares the same dense inputs and paths, alternating blur off and on in four pairs per method. `gauss5` targets a normalized truncated Gaussian. `engine5` and `engine7` use Flutter image filters at exactly the `box5` and `box7` nominal knots and the same two draws. For each engine method, test 13 global width multipliers from 1.0 to 1.3 in steps of 0.025, then use the one minimizing the maximum relative width error across the eight requested probes. Keep atlas blending coordinates fixed. Probe settings store the eight nominal requests times the multiplier. The calibrated residual standard deviation per knot is √((multiplier × knot / 32)² − 0.25). Engine controls have no interpolation certificate. Pilot measurements without calibration exceeded 15% width error and are excluded.
* **overlap** compares the same five fitted levels fed by plain, triangular and fitted source reductions. The latter two average overlapping eight-bin neighborhoods in the last pass. Each `tracking` record stores red values before and after following three translated bar patterns at the smallest width. The inputs are computed by [the integer verifier](../scale/overlap.py), with the probe positions and shifts in [patterns.dart](patterns.dart). The JSON lists box, triangle and fitted stress inputs in that order.

For `material`, `families` and `overlap`, an untimed pose at 1.5 seconds checks that blur actually covers the moving droplets. Compare the filtered pose with its own clear control on every sixth pixel in x and y, excluding the top and bottom eighths. The affected mask marks a summed absolute RGB change above 24. Report overlap as the intersection over union with the mask for `box5`. Report absolute RGB error against the filtered `box5` on **all** sampled pixels. The sample includes unchanged background. This check can catch missing glass and large misalignment. It cannot establish visual equivalence.

New recordings go to `build/continuous`. For the gallery, copy their MP4 files to `benchmarks/results/focus/video`, timestamp JSON to `benchmarks/results/focus` and posters to `docs/demos/comparisons`. Regenerate the gallery with `python3 -B benchmarks/video/catalog.py`. The two new pairs stream from the GitHub repository to keep the Pages site under its size limit. Preview a new local recording directly before publishing it.

### Sparse and local atlas trials

Each build selects a separate benchmark. Use the same Flutter version as the bilinear suite. For Android use `build.py android speed`, `build.py android panel` or `build.py android minimax`, then the same seven-minute Firebase game loop procedure. Keep the session names separate. Timings use three shuffled rounds of 240 frames per method after 24 warmups. Each includes a blur-off control and the 13-step width calibration for each engine control.

```sh
python3 -B benchmarks/focus/build.py speed
python3 -B benchmarks/focus/run.py bench --width 3840 --counts 8 --methods shuffle5,tap5,eight5,sparse5,box5,engine5,engineShuffle5,clear --samples 240 --repeat 3 --output benchmarks/results/focus/mac-speed.json
python3 -B benchmarks/focus/record.py --speed

python3 -B benchmarks/focus/build.py panel
python3 -B benchmarks/focus/run.py bench --width 3840 --counts 8 --methods box5,boxRegion5,shuffle5,shuffleRegion5,engine5,clear --samples 240 --repeat 3 --output benchmarks/results/focus/mac-panel.json

python3 -B benchmarks/focus/build.py minimax
python3 -B benchmarks/focus/run.py bench --width 3840 --counts 8 --methods minimax5,tap5,shuffle5,box5,engine5,clear --samples 240 --repeat 3 --output benchmarks/results/focus/mac-minimax.json
python3 -B benchmarks/focus/record.py --minimax
python3 -B benchmarks/focus/report.py
```

* `speed` uses 100 droplets. Compare explicit spectral reads (`sparse5`) with bilinear spectral (`tap5`), 16 shuffled footprints (`shuffle5`) and eight (`eight5`). `engineShuffle5` gives the engine the same shuffled input grid. `pattern` records the actual experimental sampler, so the report detects fallback.
* `panel` draws eight rounded controls in the bottom eighth of the screen. `boxRegion5` and `shuffleRegion5` restrict preparation to that area with a filter margin. The calibration still uses full-screen strips. The pose samples every sixth pixel in the bottom eighth. `cropPeak` compares each restricted variant with its own full-grid pose. `rows` counts stored atlas rows per level.
* `minimax` tests the new permutation on the same 100 droplets. The additional untimed `checks` array stores eight translations by eight strips. Entries give the mean of a 3×5 checker, the mean of the matching minimax binary mask, and the mean squared change in the checker channel versus the prior shift (zero placeholder at shift zero). The first two use a fixed central 256×8 patch. For the third, follow the patch one pixel right per frame. Pool mean squares over the seven transitions and eight widths, then take the square root. The strip positions, rounding and scene differ from the [separate CPU motion model](../scale#sparse-permutations-and-local-preparation).

## Known source damage

```sh
python3 -B benchmarks/focus/updates_report.py
python3 -B benchmarks/focus/build.py updates
python3 -B benchmarks/focus/run.py bench --width 3840 --counts 8 --methods box5,cache5,gate5,adaptive5,engine5,engineGate5,clear --samples 132 --repeat 3 --output build/mac-updates.json
python3 -B benchmarks/focus/build.py density
python3 -B benchmarks/focus/run.py bench --width 3840 --counts 8 --methods box5,mass5,minimax5,engine5,engineGate5,clear --samples 132 --repeat 3 --output build/mac-density.json
python3 -B benchmarks/focus/record.py --density
python3 -B benchmarks/focus/record.py --fresh
```

For each Android session use `build.py android updates` or `build.py android density`, then the game-loop procedure above. The app knows the physical bounds of the edits. In these files the existing `lights` field indexes workloads 1 through 5. The first three cover a 10×10 blinking square, the same square plus a card changing every fourth build and a moving procedural full frame. The other two spread or pair alternating 8×16 lights. `actions` aligns the decision with the measured Flutter frame number. `edits` contains 30 untimed atlas readbacks per session. Values are operation, ideal pending bound, peak difference, sum of absolute differences, number of channels tested and, in the second suite, light count. The sparse comparator has no pending damage allowance. A zero in that field does not bound sampling error.

The recordings use smoothly pulsing lights. Copy the generated `city-*` MP4s from `build/continuous` into `benchmarks/results/focus/video`, JSON into `benchmarks/results/focus` and JPEG into `docs/demos/comparisons`. Regenerate with `python3 -B benchmarks/video/catalog.py`. Counts of reused frames include recording warm-up, while the real playback sample count uses the timestamp list.

## Full-resolution pans

Use a Mac with the desktop Flutter SDK. The test generator translates a procedural skyline by integral physical pixels and draws 100 moving droplets. The source remains full resolution and the same image goes to the display and the filter. The cache sees displacement supplied by the generator. No video is recorded during frame timing.

```sh
python3 -B benchmarks/focus/build.py pan
python3 -B benchmarks/focus/run.py bench --width 3840 --counts 8 --methods box5,pan5,minimax5,engine5,enginePan5,clear --samples 132 --repeat 3 --output build/mac-pan.json
python3 -B benchmarks/focus/build.py smooth
python3 -B benchmarks/focus/run.py bench --width 3840 --counts 8 --methods box5,pan5,linear5,mid5,engine5,clear --samples 132 --repeat 3 --output build/mac-early.json
for mode in pan midpoint linear panfresh; do
  python3 -B benchmarks/focus/record.py --"$mode"
done
python3 -B benchmarks/focus/pan_report.py
```

Use `build.py android pan` or `build.py android smooth` for the game loop on Firebase devices, as above. The archived `*-pan.json` and `*-smooth.json` use [commit 7e93137](https://github.com/Rahiche/hyperblur/tree/7e93137), where midpoint and linear reconstruct the second pass directly. Run the same smooth build command at that commit to reproduce those second-pass runs. The current smooth build corresponds to `*-early.json` and `mac-repeat.json`. It transfers partial sums during the first pass or uses hardware filtering for linear. Keep comparisons within each session.

The lights field selects workloads 6, 7, 8 and 9 for an eight-pixel horizontal step, a one-pixel horizontal step, a diagonal (3,2) step and a three-pixel vertical step. The direction reverses after 48 builds. Actions are recorded per Flutter frame and include both exact alignments and approximate updates. Each method gets 24 warm-up samples. The exported atlas probes use 16 steps per pattern, reversing after eight. For the smooth builds, 7 and 9 use vertical bars plus horizontal thin lines. Probe 10 changes polarity across a field of one-pixel columns. Probe 11 uses a mirrored luminance ramp. Each entry lists peak and sum of absolute differences, channel count, peak temporal change in signed error, sum of squared temporal changes, ideal bound and reused area. Sparse has no bound or history. The original pan build stores just peak, sum and count per method plus the nearest cache's bound and area. Use the Python report with `--write` to regenerate the browser tables.

For the gallery, copy the generated skyline MP4 files from build/continuous into benchmarks/results/focus/video, the JSON files into benchmarks/results/focus and the JPEG files into docs/demos/comparisons. Regenerate the catalog as above. The camera uses wall time during capture. The nearest and fresh clips were recorded with the earlier build, and midpoint and linear were recaptured with the updated implementation. The recordings have independent timestamps.

## Mobile breakdown and transitions

Use the physical Android command above with a ten-minute timeout. The Firebase project is chosen by the operator. The build flags below select separate APKs. Run a suite before building the next one. Test Lab exports a single game-loop JSON per session. The repository stores those samples without the device logs. The two Pixel models are caiman API 35 and panther API 33. Samsung models are a14xm API 34 and a05s API 35.

```sh
python3 -B benchmarks/focus/build.py android mobile
python3 -B benchmarks/focus/build.py android blend
python3 -B benchmarks/focus/build.py android confirm
python3 -B benchmarks/focus/blend_report.py
python3 -B benchmarks/scale/blend_bound.py
```

The first two suites use caiman and a14xm. The last uses all four, with a second independent booking of the same A05s APK for the repeat. Each trial discards 24 frames and logs separate UI, raster, frame span, frame number and vsync samples. Use explicit `--project` and `--device` in the Firebase command. The confirmation requests the highest same-size display mode and samples the Android display rate and thermal status between trials. This does not lock clocks or guarantee presentation. Measurements use wall-clock animation. Frame sequences therefore differ when one method misses more deadlines. Fixed-pose and fixed-time quality checks are separate.

For `mobile`, the legacy `lights` field selects the source. 12 shades a moving viewport, 13 copies it from a matching pre-rendered document, 14 draws and filters the whole document and 15 retains that whole-document result. Only compare 12 with 13 or 14 with 15 directly. Border coordinates and grid phase change between pairs. The `cost` tuples give source preparation and shape bookkeeping on the UI thread in microseconds, then the displayed document offset. These are host intervals. The generated skyline is full resolution throughout.

The transition builds instead use two full-size layers. The `gpu` prefix selects analytic glass. The calibration probes share the downstream blur path and substitute a dense input before the transition, except for the explicit sparse reducer. The blend checks use actual composites. Each vector stores maximum absolute error, summed absolute error, summed squared error, maximum change in signed error from the previous sample, and channel count. Compare all guarded cells and all five stored levels. The 12-sample probes advance 1/8 second. The extra 32-sample probes advance 1/60 second. Fine stripes are mirrored to keep every eight-pixel mean constant while the correct answer changes. The matched native Android harness is [in ports/gles](../ports/gles).

```sh
python3 -B benchmarks/focus/build.py confirm
python3 -B benchmarks/focus/run.py bench --width 3840 --counts 8 --repeat 3 --samples 140 --methods gpuProject5,gpuCopy5,gpuCenter5,gpuQuad5,gpuDirect5,gpuBox5,gpuEngine5,gpuClear,box5,clear --output build/mac-confirm.json
python3 -B benchmarks/focus/record.py --blend
python3 -B benchmarks/focus/record.py --blendfresh
python3 -B benchmarks/focus/record.py --blendquad
```

The recorder writes to `build/continuous`. Regenerate the page data with `python3 -B benchmarks/focus/blend_report.py --write` after updating the checked-in samples. CI checks the generated file. Frame rate is the span of vsync timestamps converted to frames per second, with one fewer interval than frames.

## Full-resolution changing cards

```sh
python3 -B benchmarks/focus/build.py android feed
# Run build/ports/focus.apk as a game loop before building the next variant.
python3 -B benchmarks/focus/build.py android strips
python3 -B benchmarks/focus/feed_report.py
```

Use the physical device commands from the transition study. The first build measures rows with and without a copy. The second substitutes two direct strip methods for the extra copy and minimax trials. Keep the outputs separate as `{device}-feed.json` and `{device}-strip.json` in `benchmarks/results/focus`. The helper project in the user cache and the APK are reused on each build. Both apps request the fastest same-size mode. Keep recording off.

Each of three rounds shuffles all 30 conditions. Allow 24 warm-up and retain 108 app frames per condition. For each produced frame, scroll nine physical pixels. Rasterize newly visible cards and discard entries outside the viewport. Replace the chart in the third visible slot every 13 steps. Swap selected card content every 79 steps. The app uses presentation time for the 100 moving droplets. Load 16 uses occasional edits, 17 additionally regenerates the second visible item every frame and 18 regenerates every visible item. Feed position is indexed by frame count to keep work comparable. The rate in pixels per second therefore varies with achieved cadence. Probes and recordings use the same feed generator. Recordings use a wall-clock index at 60 steps per second with load 17. The recorded demo scrolls farther and reverses direction.

All methods produce the same full-width card images. Fresh dense, mirror, minimax and the Flutter grid first composite into a full-size image. The row cache retains only horizontal blur data in addition to those images. The copy ablation also builds the full-size composite for presentation. The direct strip and regularly spaced 4×4 control draw from cards without the composite. The regular control uses a low-filtered draw and replicates viewport edges. Near a card boundary sampling a band can differ from a regular lattice on a complete image. The main methods use the same analytic glass. The two non-GPU-prefixed controls use the older clip painter. The image-filter comparison replaces the reduced grid's residual filters with calibrated Flutter filters.

To reproduce the separate Mac footage, build with `python3 -B benchmarks/focus/build.py feed`, then run `python3 -B benchmarks/focus/record.py --feed`, `--feedfresh` and `--feedthin` separately. The output directory is `build/continuous`. Preserve the timestamp JSON with the corresponding MP4. The browser player uses the clips in `benchmarks/results/focus/video`.

### Physical iPhone runs

The iOS runner uses the same live, full-resolution feed, 90 trials and untimed quality probes. Build on a Mac with Flutter, Xcode and the iOS SDK. For a compile check, omit `--sign`. For device tests, sign in to Xcode and set `HB_DEVELOPMENT_TEAM` locally. With `--sign`, Xcode can register the benchmark bundle ID and create development signing assets through automatic provisioning. The signed archive stays in the user cache.

```sh
python3 -B benchmarks/focus/build.py ios strips --sign
python3 -B benchmarks/focus/build.py ios feed --sign
```

Set `PROJECT` to the Firebase project. Check the current Test Lab catalog before selecting a device. This example runs the strip variant on an iPhone 16 Pro. Use a new results directory for each run.

```sh
gcloud firebase test ios models list --project="$PROJECT"
gcloud firebase test ios run --project="$PROJECT" --type=game-loop \
  --app="$HOME/Library/Caches/HyperBlur/hb_focus_ios/build/focus-strips.ipa" \
  --device=model=iphone16pro,version=18.3,locale=en,orientation=landscape \
  --timeout=10m --no-record-video --results-dir="focus-strips-$(date +%s)"
```

Retrieve `GameLoopResults/flutter.json` from the test artifacts. Supply the expected landscape screen size in physical pixels and the hardware refresh ceiling independently of the file. For the other session use `focus-feed.ipa` and `--study feed`.

```sh
python3 -B benchmarks/focus/feed_report.py --iphone /path/to/flutter.json \
  --study strip --screen 2622 1206 120
```

Use `--screen 1334 750 60` for the third-generation iPhone SE. The `--iphone` command checks a single session without modifying the chart. Running `feed_report.py` without arguments verifies all published Android and iPhone feed and video sessions against the chart. Use `--write` to regenerate it. The three groups of columns correspond to loads 16, 17 and 18. Frame rate comes from Flutter vsync intervals. The hardware maximum and Flutter's reported display rate may differ from the observed cadence. iOS thermal states come from `ProcessInfo` and use a different scale from Android. A successful build or Test Lab status alone supplies no timing evidence.

### Live glass on changing frames

Run two separately built game loops per model. Use the Android and iPhone device commands above. Run each APK before the next build replaces it. The iOS archives are `focus-live.ipa` and `focus-joined.ipa`. Use distinct output directories, landscape orientation, recording off and a 14-minute timeout on slower Android hardware.

```sh
python3 -B benchmarks/focus/build.py android live
python3 -B benchmarks/focus/build.py ios live --sign
# Submit both apps, then build the second comparison.
python3 -B benchmarks/focus/build.py android joined
python3 -B benchmarks/focus/build.py ios joined --sign
python3 -B benchmarks/focus/feed_report.py
```

Store raw game-loop JSON as `{model}-live.json` for A and `{model}-live-b.json` for B. Each session shuffles its workloads three times and logs 108 Flutter timings per trial after 24 warm-ups. The original clear and clipped reference paths also run during calibration. The raw field `lights` selects the source.

* 18 redraws every visible card. The recorded scroll, chart content and substitutions are indexed by produced frame. The original path snapshots each item before compositing. One image draws the same card commands with a local clip and integer translation directly into one full-size target.
* 19 creates one new full-size image from the landscape shader per produced frame. The scene index switches every 45 steps. A still frame never supplies the next blur.
* 20 draws a time-varying gradient, moving rectangles and one-pixel lines into a new full-size texture each step. This cheaper source runs only in B.

These are Flutter scene-generation workloads. Neither single-image test includes camera or video decoding. Every method pays for generating the background. The filter consumes only the current source. The step index fixes background content while a separate wall clock animates the 100 droplets. App intervals, raster duration and frame span exclude display presentation. Recording the feed directly changes the cost of making the source. That saving cannot be assigned to the filter alone.

| Raw method | Draw and reduction |
|---|---|
| gpuBox5 / gpuEngine5 | Original material with the dense bank or calibrated engine filters |
| gpuAll5 / gpuStrip5 | Direct dense or mirror strips from individual card images |
| gpuOpen5 / gpuBound5 | Package drop painter with the full cell or its conservative tight rectangle |
| gpuFlat5 | One full-size target with the original material |
| gpuFused5 | One target and tight rectangles, dense bank |
| gpuEngineBound5 | Same source and tight rectangles with calibrated engine filters |
| gpuQuick5 | Same source and tight rectangles with the approximate minimax pattern |
| gpuJoined5 | Same source and tight rectangles with the two dense filtering directions recorded together |
| gpuClear | Original analytic glass without blur |

In B, the combined filter must be supported. The 16 atlas probes compare every RGB channel in all five guarded levels against the regular dense path. Five full-feed readbacks compare the tight painter with the open painter and the single-target variants with the original dense material. Each entry in `drawChecks` gives the peak RGB channel difference, total absolute difference, number of channels differing by more than four, and channel count. These are untimed. Calibration checks blur widths through eight strips and coverage against a separate clip painter. The initial B runs on the [A14](../results/focus/rejected/galaxy-joined-flipped.json) and [A05s](../results/focus/rejected/a05s-joined-flipped.json) used an extra input inversion in the OpenGL ES shader. Both failed width and coverage checks. We excluded those sessions, removed the inversion and repeated the full suite on both models. The Metal and Vulkan shader branches were unchanged.

### Public widget on physical phones

Use `python3 -B benchmarks/focus/build.py android widget` or `python3 -B benchmarks/focus/build.py ios widget --sign` and the same game-loop procedure. The iOS archive is `focus-widget.ipa`. Save each result as `{model}-widget.json`. The [benchmark](widget.dart) uses the actual `HyperBlurLive` widget and its five-level default pipeline. An integer notifier repaints the widget with a fully redrawn, scrolling feed. Every trial uses steps 1 through 132 for the feed and the glass pose, and records the last 108. Each of three shuffled rounds compares four ways of drawing the scene.

* **Card snapshots** creates each card image and a composite before passing the current frame to `HyperBlurLive.image`.
* **One input image** draws the same cards directly into one image and returns it to `HyperBlurLive.image`.
* **Canvas** uses `HyperBlurLive` with the background callback. Its canvas already uses logical coordinates. The feed painter converts back to physical pixels.
* **Canvas · wide** uses the same callback with tight bounds disabled on the drop painter.

All four modes include creation of new content. The two image suppliers retain ownership of the current image. Each timed frame ID comes from the glass callback. The report checks that the study parent never rebuilt during the trial and rejects missing frames or mismatched physical sizes. It verifies complete RGB readbacks at steps 13 and 79 against Canvas. Each `checks` entry stores the step, method, peak channel difference, total absolute difference and count above four codes. For both the public widget and the live feed captures, the checks reject a mean difference above one code or more than 0.1% of channels above four codes in any comparison. We added these limits after rejecting an initial harness that applied the device scale twice. The report includes only the corrected runs. Use the Flutter widget workload on the [chart](https://rahiche.github.io/hyperblur/benchmarks.html#stream) for results. Its source timing, motion and repaint protocol differ from the live A and B workloads above.
