# Weave inside Flutter’s Metal render pass

> **Follow-up.** The [packed grid experiment](RECONSTRUCTION.md) removes the full-screen Metal draw and measures the window layer’s scaling cost. It beat Flutter direct paint at 4K on this Mac.

**The tile shader works on a fresh Flutter scene.** This experiment goes beyond the [panning texture study](ARCHITECTURE.md). The source is the animated Flutter city shader at 3840×2160, the app renders a new pose every frame, and the timer includes final composition. All tests used one Apple M3, macOS 26.3, Flutter 3.47.5 profile mode, Impeller Metal and σ64.

## What won

| 4K city | Frame ready, ms | Round p95, ms | GPU span, ms | Raster, ms | On-chip wins |
|---|---:|---:|---:|---:|---:|
| On-chip full screen | **14.640** | 16.203 | 13.746 | **0.573** | — |
| Weave Live | 15.057 | 16.364 | 14.111 | 2.082 | 97/170 |
| Minimax | 14.812 | 16.300 | 13.954 | 1.914 | 124/170 |
| Flutter blur on an image | 15.193 | 20.602 | 14.246 | 2.379 | 114/170 |
| Flutter blur on the scene paint | **14.030** | **16.072** | **12.545** | 0.590 | 72/170 |

The on-chip path beat the three image-based paths in the aggregate. Its advantage over Weave Live was small and inconsistent. The median of matched block differences favored on-chip by 0.096 ms over Weave Live, 0.362 ms over Minimax and 0.415 ms over image-based Flutter blur. Direct Flutter paint led on-chip by 0.168 ms on this paired measure. A difference of separately aggregated medians can be larger than the typical difference on the same poses.

The direct Flutter control uses `Paint.imageFilter = ImageFilter.blur(...)` on the same procedural scene draw. This gives Flutter the same opportunity to avoid a separate source image. The three image-based pipelines consume a new full-resolution `ui.Image` each frame. The two direct methods paint without that snapshot. Their gain bundles the effect of changing the rendering pipeline with the cost of the filter itself.

| City launch seed | On chip | Weave Live | Minimax | Flutter image | Flutter paint |
|---|---:|---:|---:|---:|---:|
| 812 | 14.640 | 15.057 | 14.812 | 15.193 | 14.030 |
| 204 | 15.079 | 15.081 | 15.271 | 15.277 | 14.650 |
| 548 | 12.545 | 13.483 | 14.630 | 14.172 | 12.825 |

## How it runs

The [Flutter painter](main.dart) uses the same time, resolution and shader uniforms for each participant. A [marker image](impeller/pass.dart) under the opaque full-screen paint identifies the experimental pass. The [macOS runner](impeller/Pass.swift) observes render encoding inside its own process. It defers the store decision on eligible multisample attachments. A tagged encoder runs the tile shader immediately before ending the pass. Unmarked encoders retain the regular multisample resolve. [Metal store actions](https://developer.apple.com/documentation/metal/mtlstoreaction/unknown)

The [tile kernel](impeller/pass.metal) processes 32×16 pixels at once. Four groups of 32 lanes sum four rows each on the GPU. The next kernel combines eight stripes into one 32×32 area mean. It handles partial bottom rows and replicates the viewport edge for the filter. The [Weave corner filter](architecture/tiles.metal) makes the small grid. A final Metal draw expands that grid into Flutter’s original output surface on the same command buffer. No image readback, CPU wait, texture notification or method channel is needed during the frame. [Apple’s tile-based MSAA example](https://developer.apple.com/documentation/Metal/improving-edge-rendering-quality-with-multisample-antialiasing-msaa)

The separate **snapshot path** tags a Flutter picture with one extra column. It replaces that image’s resolve and mipmap generation with the tile reduction. It copies only a padded rectangle of knots into the top left of the existing allocation. Flutter clips and expands it with an ordinary image draw, so the app can still draw sharp controls above it. The active knots occupy 121×69 pixels at 4K. A tightly cropped copy caused an 8.6-code edge error on a pilot image. Rounding the copy dimensions up to eight pixels passed the edge checks. The engine still allocates the large backing texture.

**Integration limits.** These are isolated experiments in the generated macOS runner. They intercept Objective-C Metal encoder methods in that process and rely on the tested engine’s pass layout. No engine installation, public package API or production renderer was changed. A production implementation needs explicit render-pass integration and validation on additional devices. The direct variant blurs the whole attachment, including anything else painted into it. It reads one MSAA sample because the lab uses opaque, full-coverage quads without per-sample shading. Arbitrary antialiased shapes, transparency, mixed content and partially covered samples need a different resolve. The synthetic markers are only safe for the known draws in this lab.

## Timing boundary

* Start with Flutter’s reported vsync. Match Metal commits within each build-to-raster-finish interval. Track the IOSurface backing Flutter’s final resolve and observe that same surface being assigned to the Flutter view’s Core Animation layer before the surface is reused.
* Finish at the latest of Flutter raster finish, final GPU completion and layer assignment. The layer assignment can precede GPU completion. This metric includes app-side frame production and handoff. Physical scanout, the compositor’s eventual display time and input latency are outside the measurement.
* The [schedule](paired.dart) warms each method for 20 frames. It shuffles the order for each five-pose block, drops the first frame after switching and records the other four. Each 4K city launch requests three rounds of 80 frames per method. The [reporter](pass_report.py) removes a block for everyone if a method’s submission count departs from its mode, a surface handoff cannot be matched, or the on-chip marker does not match the method. The city retained 170 of 180 blocks, with 680 frames per method.
* Report the median of round medians within a launch and the median across launches. Apply the same aggregation to nearest-rank round p95s. A win compares the medians of four matching frames in a block. The GPU span includes gaps between commands. Flutter raster is the framework’s own raster duration. Absolute times moved with machine load. Other builds ran on this shared Mac during parts of the study.

## Quality and motion

We checked each pixel against the same clamped Gaussian reference in encoded RGB. Each rendered scene was regenerated at the same pose in a separate offscreen Flutter picture for scoring. The two 1376×768 photos use image draws, including for the Flutter paint control. Timing uses the onscreen target, so the quality checks do not capture display color conversion.

| Method | Step width, px | Lowest PSNR, dB | Peak error /255 | Thin-line error /255 | Largest tracked change /255 |
|---|---:|---:|---:|---:|---:|
| On chip | 162 | 52.05 | 3.73 | 0 | 1 |
| Weave Live | 162 | 48.89 | 6.20 | 1 | 1 |
| Minimax | 158 | 47.27 | 8.24 | 0 | 128 |
| Flutter image | 162 | 41.69 | 16.92 | 24 | 32 |
| Flutter paint | 162 | 41.69 | 9.51 | 0 | 0 |

The calibrated Flutter sigma was 110.855 for both built-in paths. The 10–90% edge width checks the actual visible radius. The on-chip and Weave Live outputs cleared the existing limits of 40 dB, eight peak codes, two thin-line codes and one step per frame. Flutter paint was especially stable in motion but exceeded the peak-error limit. The [motion test](fine.dart) follows a grid of interior points over 32 integer shifts on each of four pattern sets, including the masks that caused the earlier flicker. Fractional motion remains untested.

## Where the result changes

| App-side frame time, ms | On chip | Weave Live | Minimax | Flutter image | Flutter paint |
|---|---:|---:|---:|---:|---:|
| 4K tide, full screen | 14.191 | 13.681 | 14.223 | 14.441 | 13.668 |
| 1080p city, full screen | 8.683 | 8.665 | 8.668 | 8.667 | 8.675 |
| 4K city, snapshot path | 14.652 | 12.710 | 13.710 | 13.800 | 12.938 |

Each row uses one launch with 57/60 complete blocks. At 1080p the handoff dominated, even though the on-chip GPU span was 4.224 ms against Weave Live’s 4.349 ms. In the snapshot trial the on-chip path won only 14/57 blocks against Weave Live. This makes Weave Live the better default for an image inside a Flutter UI. Compare methods within each row. CPU and GPU clocks, concurrent work and launch order make absolute numbers from different runs hard to compare.

The first tide and snapshot runs overlapped heavy machine activity. Both remain archived as `tide-busy` and `image-busy`. The first tide trial retained 58/60 blocks, with on-chip winning 17/58 against Weave Live and a 45.49 ms on-chip p95. The first snapshot run retained only 47/60 blocks, below the reporter’s 90% threshold. The repeats above used a different seed and background work was still present. These secondary trials are exploratory.

With the timing probes disabled, every method reached 60.0 app frames/s in a separate sequential 4K city run. Median Flutter raster times were 0.753 ms on chip, 2.449 ms for Weave Live, 2.449 ms for Minimax, 2.989 ms for Flutter image and 0.905 ms for Flutter paint. The native integration still runs in this trial. The faster raster result does not imply a higher displayed frame rate.

A separate eight-group pilot used a 16×16 dispatch after an earlier 8×32 layout failed the width check. At 720p the corrected layout restored the 162-pixel step width. In one 4K city launch it reached 14.017 ms vs 14.152 for Weave Live, 14.357 for Minimax, 14.336 for Flutter image and 13.796 for Flutter paint. It won 25/58 blocks against direct Flutter paint. The main study keeps four groups throughout.

## Reproduce

From the repository root, verify the [saved timings and image scores](../results/weave/impeller) using Python 3.10+ with the standard library.

```sh
python3 -B benchmarks/weave/verify_pass.py
python3 -B benchmarks/weave/pass_report.py benchmarks/results/weave/impeller/eight-city.json.gz
```

For new measurements use a compatible Apple silicon Mac with Xcode and Flutter. The [runner](run.py) generates the isolated profile app under the user cache. Select **On chip** in the top row of the preview for the snapshot path. Use **Test flicker** to cycle the patterns. The separate **Metal lab** button opens the earlier pan experiment. Close the preview before timing.

```sh
lab=benchmarks/weave/run.py
python3 "$lab" build
python3 "$lab" play --width 1920
```

The direct path takes over the whole pass. Run it in the actual Flutter window without preview controls. The command below cycles the five methods at matched poses. All timing runs use four SIMD groups per tile and three rounds.

```sh
methods=chip,stable,minimax,engine,enginePaint
for seed in 812 204 548
do
  python3 "$lab" live --width 3840 --methods "$methods" --paired --metal --direct \
    --samples 80 --seed "$seed" --name "end-city-$seed"
done
python3 -B benchmarks/weave/pass_report.py build/weave/end-city-{812,204,548}
python3 "$lab" live --width 3840 --methods "$methods" --paired --metal --direct \
  --scene 1 --samples 80 --seed 204 --name end-tide2
python3 "$lab" live --width 1920 --methods "$methods" --paired --metal --direct \
  --samples 80 --name end-hd
python3 "$lab" live --width 3840 --methods "$methods" --paired --metal \
  --samples 80 --seed 204 --name end-image2
python3 "$lab" live --width 3840 --methods "$methods" --direct --samples 80 --name end-fps
python3 -B benchmarks/weave/live_report.py build/weave/end-fps
```

For the separate quality and motion tests, install NumPy, SciPy and Pillow in the Python environment used for scoring.

```sh
python3 "$lab" quality --width 3840 --methods "$methods" --direct --name end-quality
python3 -B benchmarks/weave/report.py build/weave/end-quality
python3 "$lab" fine --width 3840 --methods "$methods" --direct --name end-fine
python3 -B benchmarks/weave/live_report.py build/weave/end-fine
```
