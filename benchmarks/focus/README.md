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
