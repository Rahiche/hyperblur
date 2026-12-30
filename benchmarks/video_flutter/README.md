# Hardware video in the Flutter package

This test embeds the public `HyperBlurVideo` widget in a release Flutter app, with an independently animated marker over a 16:9 viewport. The same local [AVC file](../ports/gles/reel.mp4) drives every path. Only the compressed file goes through the asset loader. There is no precomputed blur, temporal reuse, CPU pixel upload or full-size RGB staging in the direct renderer. The optional RGB reference and the untimed readbacks are benchmark controls. A static video frame is never substituted for a missed input.

## Run on physical devices

Build from the repository root. The harness creates disposable projects in the user's Flutter build cache. It reuses the [native game loop hosts](../ports) from the previous studies. Use a configured Android SDK or Xcode with the iOS platform installed. For a signed iPhone release set `HB_DEVELOPMENT_TEAM` in your shell and sign into Xcode. Select a Test Lab project with `PROJECT`.

```sh
python3 -B benchmarks/video_flutter/build.py android
gcloud firebase test android run --project="$PROJECT" --type=game-loop \
  --app="$HOME/Library/Caches/HyperBlur/hb_texture_android/build/texture.apk" \
  --device=model=caiman,version=35,locale=en,orientation=landscape \
  --device=model=panther,version=33,locale=en,orientation=landscape \
  --device=model=a14xm,version=34,locale=en,orientation=landscape \
  --device=model=a05s,version=35,locale=en,orientation=landscape \
  --scenario-numbers=1 --no-performance-metrics --no-record-video \
  --timeout=8m --num-flaky-test-attempts=0 --results-dir="hb-texture-$(date +%s)"

python3 -B benchmarks/video_flutter/build.py ios --sign
gcloud firebase test ios run --project="$PROJECT" --type=game-loop \
  --app="$HOME/Library/Caches/HyperBlur/hb_texture_ios/build/texture.ipa" \
  --device=model=iphone16pro,version=18.3,locale=en,orientation=landscape \
  --timeout=8m --no-record-video --results-dir="hb-texture-ios-$(date +%s)"
```

Run the same iOS command with `model=iphonese3,version=26.3` for the SE. Each dense binary runs twice on each target, using fresh result directories. Android has two additional sessions. Build with `android singlePass` or `android stratified` and run the resulting APK before building the next variant. Save `game_loop_results/results_scenario_1.json` on Android or `CustomResults/flutter.json` on iOS as `benchmarks/results/video-flutter/{device}-{session}.json`. Device keys in command order are pixel, pixel7, galaxy, a05s, iphone16pro and iphonese3. Session keys are dense, repeat, single and stratified. A successful cloud exit can still contain an error record. The first iPhone build did not obtain a valid decoder callback. Its runs are excluded. The measured build waits for an explicit asynchronous completion and verifies hardware use.

Run `python3 -B benchmarks/video_flutter/report.py` to check the committed records and chart. Add `--write` to regenerate `docs/decoder-data.js`. Rebuild the independent reference with `python3 -B benchmarks/video_flutter/reference.py` using FFmpeg and NumPy. Different decoders can give different rounding. The chart uses the stored reference.

## Protocol

* The app presents 128 frames per pass, with cuts at indices 32, 64 and 96. The validator checks the exact sequence of presentation timestamps against the source cadence within five microseconds. Android uses MediaCodec with a hardware capability check and verifies each SurfaceTexture timestamp. iOS requires VideoToolbox hardware and checks its active session property. The iOS queue orders compressed packets for presentation and retains decoded buffers when reordering requires it.
* The package uses an 8×8 dense reduction and a separable Gaussian on the resulting grid. Each stage pairs adjacent filter taps for hardware interpolation. The width parameter is 48 source pixels. Full and panel modes write a 1920×1080 output. The panel extends from (0.08, 0.14) to (0.72, 0.62) with a 68-pixel corner radius. Compact mode writes the 240×135 filtered image and lets Flutter enlarge it. Each comparison keeps the output dimensions identical. The staged control first materializes every video pixel as RGBA8. It uses a dense RGB reduction, the same residual filter and the same output geometry. Android varies the reduction schedule and iOS also changes when YUV converts to RGB. The difference includes these consequences of staging.
* **Paired native rendering** runs both paths on one decoder frame, in pseudorandom order. Three rounds per mode discard the first 16 frames and omit indices 31, 32, 64 and 96 in every round. This leaves 108 paired observations per round. Measurements start after texture acquisition. Android measures submission through glFinish before the surface swap. iOS measures Metal command buffer GPU time. No time here includes Flutter composition or presentation. Rows store the timestamp, acquisition duration, direct duration, copy duration, whether the copy ran first and optional quality statistics. Times are in microseconds.
* **Playback** tests compact and panel outputs at 30 video requests/s with a separate animation running on the Flutter frame clock. Each round shuffles all four treatments. Each trial reopens the decoder, then presents 128 frames. The first 16 are excluded. The update time is the Dart round trip through decoder acquisition and rendering to the native reply. Metal waits for command completion. The Android surface swap can queue a buffer before the GPU finishes. Flutter frame span is measured from vsync through raster finish for the frame timings reported in the trial window. A 180 ms reporting grace period may miss trailing callbacks. Samples include build and raster durations. These can overlap native work. Neither count indicates actual screen presentation or end-to-end touch latency.
* **Image checks** read back both native results on five untimed frames, and separately sample the displayed Flutter texture at 160×90. Native quality is the peak absolute RGB error, sum of absolute errors, number over four codes, and total direct brightness. The report checks that mean error stays below two codes per frame. Flutter checks 24 blocks against independently decoded and filtered luma/chroma. A mean block error of three codes or more across the five frames, a missing cut or a black frame fails validation. These are regression checks for this reel. The downscaled check has limited sensitivity to fine details and does not certify other footage.

The [interactive results](https://rahiche.github.io/hyperblur/benchmarks.html#decoder) show medians of three round medians, or three within-round p95 values when selected. Compare within a session. The two mobile backends use different timing boundaries.

The details also split the native measurements by position in the pair. For each round, the first-position medians take the direct times on frames where direct ran first and the copy times where the copy ran first. The second-position medians use the complementary subsets. This controls for order at the expense of exact frame pairing. The rows are pseudorandomly assigned with the same seed for repeatability. Compare with the separate playback trials for a workload without two draws of each frame.
