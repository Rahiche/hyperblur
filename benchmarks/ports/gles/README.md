# Synchronized Android rendering

A native Kotlin and OpenGL ES 3 application runs in landscape on physical phones. It uses the package shader sources, fitted coefficients and full-size city and mountain layers. The final shader draws a moving liquid pair in each of 50 cells. Its layout, lighting and depth animation differ from the Flutter scene. Compare methods inside this harness.

From the repository root, with the Android SDK and Gradle wrapper available, build and run on an authorized Test Lab project.

```sh
bash benchmarks/ports/gles/build.sh
gcloud firebase test android run --project="$PROJECT" --type game-loop \
  --app=build/ports/glass.apk --scenario-numbers=1 \
  --device=model=a14xm,version=34,locale=en,orientation=landscape \
  --timeout=10m --no-performance-metrics --no-record-video --num-flaky-test-attempts=0
python3 -B benchmarks/ports/gles/report.py
```

Other physical axes use caiman and a05s on API 35. The app requests the highest same-size display mode. All intermediates are RGBA8. Each round shuffles all methods and endpoints. We report medians of five round medians with 16 warm-up frames and 84 measured frames per condition. The same 1/60-second steps drive each trial. Before timing, wait for preceding work. Then measure from the CPU issuing the first command through a final `glFinish`. This is synchronized wall time including submission, driver and waits. It excludes the following buffer swap. It cannot stand in for asynchronous presentation rate, hardware timer queries or power.

Preparation draws a new mask and creates five filtered bands. The full endpoint repeats that work then also draws the full-size composite and animated glass to the default framebuffer. The clear control only exists at the full endpoint. The preparation and full measurements use separate trials. Avoid subtracting the two medians to estimate a single pass. Initialization timings include one-time driver costs. Untimed readbacks check twelve five-band outputs against dense, with random masks on the last four. Two poses also compare every RGB component in the default framebuffer against dense. Each triple stores maximum absolute error, total absolute error and number of components.

The original startup attempt accessed the insets controller before attaching a view and yielded no valid samples. Only completed runs with the corrected startup sequence are in the report.

## Decoded video

The Android game loop has three video builds. Build one at a time and run the APK above before changing variants.

```sh
bash benchmarks/ports/gles/build.sh video
bash benchmarks/ports/gles/build.sh video split
bash benchmarks/ports/gles/build.sh video split stages
python3 -B benchmarks/ports/gles/video/report.py
```

The output names in `benchmarks/results/focus` end in `-video.json`, `-split.json` or `-stages.json`. A separate execution of the third APK on the two Galaxy models ends in `-replay.json`. The additional Pixel 7 axis uses panther on API 33. The SHA-256-checked H.264 fixture is committed. `python3 benchmarks/ports/gles/reel.py` rebuilds it from native-size central crops of the original 4K clips. Different FFmpeg versions can produce different bytes. Use the committed fixture for comparisons.

MediaExtractor reads a local file. MediaCodec sends decoded frames to a SurfaceTexture with a linear external sampler. Android timestamps must agree with the requested frame at both decoder output and texture latch. The image is displayed at 1:1, centered in landscape. A shorter panel crops the vertical extent. The video contains four 32-frame sequences with continuous timestamps. The player loops it unpaced to test capacity. It never estimates or skips an intervening frame. No motion metadata, stream preprocessing or frame history enters the filter.

Each method has a synchronized scene run and a pipelined run in shuffled order, repeated three times. The third build adds a synchronized preparation-only run for each blur. These measurements are separate draws. The timed 112 frames follow 16 warm-ups. Synchronized timing begins after texture acquisition, includes commands through glFinish, and excludes the next buffer swap. The prepare endpoint includes a full-size copy when that variant requires one, reduction, filtering and storage of all five levels. The full endpoint also presents the background in a full-size viewport and draws 50 instanced droplet pairs. The clear control keeps the rims. Pipelined rate uses 111 intervals between 112 observed frame starts. It includes acquisition, drawing, swaps and pacing. It measures processing capacity for a 30 fps input, without measuring panel presentation or input latency.

The second and third builds move the display coordinate transform to a vertex shader for all methods. Compare within each build. Direct dense gathers 16 external bilinear samples per 8×8 block. Quarter and half dense first cover 4×4 or 2×2 blocks. These are full-coverage reductions. The intermediate dimensions describe the reduction only. Split 16 and 32 distribute the same sites as the single-fragment minimax and mirror samplers over 4×4 fragments per cell. The extra RGBA8 storage introduces rounding. The lattice control uses regularly spaced sites.

Quality probes compare all guarded RGB samples in all five bands with an RGB-copy dense reference at 48 timestamps. The last two errors in each array describe the change of signed residual at adjacent frames only. There are 31 adjacent comparisons including the three hard cuts. Other frames carry zeros in those fields. Four timestamps also read back the complete surface. Decoder output, crop, conversion and driver rounding can vary by device. These probes cannot certify arbitrary content.
