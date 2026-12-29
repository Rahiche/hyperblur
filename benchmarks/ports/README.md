# Full-resolution blur export across renderers

**The live Mac result did not carry over to exports.** In the same session as HyperBlur, Flutter's built-in filter returned CPU-readable images sooner in every measured scene on the M3 and the Pixel 9 Pro. Both methods read the same original, full-resolution PNG. A second session tested fitted drawing and showed the same direction.

See the [benchmark guide](../../RESULTS.md#78-exporting-the-same-masked-images), [raw samples](../results/ports) and [live animation experiment](../live). To print all scene medians and verify the published data, use Python 3.10 or later, from the repository root.

```sh
python3 -B benchmarks/ports/report.py
```

## What is timed

One export draws an opaque original, blurs the full input once, applies the same alpha mask to the blur and composites it over the original. Timing ends with a CPU-readable 8-bit image. Separate renderers have different paths for synchronization, caching, color conversion, allocations and readback. The timed work includes these differences. We omit PNG decoding, writing files, motion, highlight painting, generating contours and presenting to the display. There are no per-frame PNG encodes. Reusing an image can let a renderer retain cached intermediates.

Each size uses three still frames from the live Mac app at 2.5 seconds. The droplet paths come from the same marching squares code. The fourth input is a black-to-white step with a full mask. Generation is separate from measurement. Native and browser builds contain no Flutter rendering code. HyperBlur uses the full-size source, spectral sampling, a guarded field and display-space color. Zooming a small background is never part of the protocol.

* **SwiftUI** uses a fresh ImageRenderer with a masked opaque blur and a scale of 1, followed by a bitmap draw.
* **Core Image** clamps the input, applies Gaussian blur, crops, blends with the alpha mask and renders to an sRGB buffer. The CIContext is reused with intermediate caching disabled. The native iOS app uses UIKit as its host.
* **Android** uses Java RenderEffect, RenderNode and HardwareRenderer, a destination-in mask, an ImageReader and a software bitmap copy. Display lists are recorded anew each time.
* **Web** uses Chrome Canvas 2D filter, destination-in and getImageData. Chrome decides whether to render in software. A repeated readback can change that choice. Transparent sampling beyond the canvas can soften the outer edge differently from clamping.
* **Flutter** draws into a new picture using ImageFilter.blur or the package pipeline and reconstruction shader, then calls toByteData for RGBA. The package parameters mirror HyperBlurImage.fromField. The engine's image filter here differs from the live app's BackdropFilter.

The black-to-white transition is measured in the red channel between 10% and 90% of full scale. HyperBlur uses σ 64 throughout. For the other APIs, begin at 64 and scale by 162 divided by measured width, bounded to 8–192. Keep the closest candidate from at most four steps, stopping within four pixels of target. Each adjustment uses single-pixel probes. Final saved scanlines are sampled every two pixels. The goal is approximate smoothness at similar strength. A matched edge does not establish perceptual equivalence on textured or moving content.

For each input we discard two warmups and record ten wall-clock durations in microseconds. SwiftUI and Core Image alternate order in one session. Flutter and one package method alternate in each of two sessions. Native Android and the browser run separately. Each summary is the median of three scene medians, excluding the calibration image. The results include all ten samples per case, 257 red scanline samples per calibration and 576 red samples per final scene. The verifier checks that unmasked pixels agree with the source on average to within one level and that masked pixels change. These samples are checks against a missing effect, flipped image or missing mask. They are not full-image quality scores.

## Build the fixtures and desktop tests

Recorded with Flutter 3.47.5, Xcode 16.4, macOS 26.3 on Apple M3 and headless Google Chrome 159.0.8154.113. Run each measurement by itself. Commands regenerate files in `benchmarks/results/ports`. Use a separate checkout to preserve recorded measurements.

```sh
python3 benchmarks/ports/setup.py export
# Only this step needs Pillow. Save the fixture hashes and validation samples.
python3 benchmarks/ports/probes.py
python3 benchmarks/ports/setup.py mac
HB_FITTED=1 python3 benchmarks/ports/setup.py mac
python3 benchmarks/ports/mobile.py mac
build/ports/mac-replay build/ports/fixtures benchmarks/results/ports/mac-apple.json
python3 benchmarks/ports/web.py
```

The Flutter runner is generated in `~/Library/Caches/HyperBlur/hb_replay`. PNGs go to `build/ports/fixtures`. The [hashes](../results/ports/fixtures.json) identify this particular render. Different GPUs or PNG encoders can yield different bytes. Send one generated set to every target in a trial. The web runner starts a loopback server, launches a fresh temporary Chrome profile, accepts the page's result and shuts down. Set `CHROME` to override the executable.

## Android on a physical Pixel 9 Pro

The project uses the existing Android Gradle wrapper, Android SDK 35 and Android Studio's Java runtime. Use the fixture export above first.

```sh
bash benchmarks/ports/android.sh
python3 benchmarks/ports/mobile.py prepare
python3 benchmarks/ports/mobile.py flutter-android
HB_FITTED=1 python3 benchmarks/ports/mobile.py flutter-android
```

These produce release APKs signed with a local test key. The three Test Lab game loops used separate allocations of the same device model and Android version. The Flutter backend was Impeller Vulkan. A test submission uses cloud resources and can incur charges. Use a project with Test Lab enabled. To repeat one session, choose native, flutter or fitted.

```sh
mode=native
gcloud firebase test android run --type=game-loop --app=build/ports/$mode.apk \
  --device=model=caiman,version=35,locale=en,orientation=portrait \
  --timeout=3m --scenario-numbers=1 --no-record-video --no-performance-metrics
```

Copy `game_loop_results/results_scenario_1.json` from the result directory printed by the CLI to `benchmarks/results/ports/android-$mode.json`. The output resolution belongs to the bitmap, independent of device orientation or screen size.

## iOS

The recorded SwiftUI and Core Image runs are **simulator only**. An optimized ARM64 iOS build ran on the iPhone 16 Pro simulator with iOS 18.5 on the M3. It uses host resources. A physical iPhone 16 Pro test on iOS 18.3 failed at signing before either app could run. The ad hoc archives passed local signature verification. No physical iOS measurement is inferred from the simulator.

```sh
python3 benchmarks/ports/mobile.py sim
xcrun simctl boot "iPhone 16 Pro"
xcrun simctl install booted ~/Library/Caches/HyperBlur/ports/sim/Replay.app
xcrun simctl launch booted org.hyperblur.nativeReplay
# After the run finishes
dir=$(xcrun simctl get_app_container booted org.hyperblur.nativeReplay data)
cp "$dir/Documents/GameLoopResults/native.json" benchmarks/results/ports/sim-apple.json
```

For a physical device, build with an active Apple signing identity, matching provisioning profile and entitlements. The script accepts `HB_SIGN_IDENTITY`, `HB_PROFILE` and `HB_ENTITLEMENTS` for each app. Use the native or Flutter bundle identifier as appropriate. Without a configured identity the script creates an ad hoc archive for local checks. Test Lab could not re-sign these ad hoc archives. Do not commit signing material.

```sh
python3 benchmarks/ports/mobile.py ios
python3 benchmarks/ports/mobile.py prepare
python3 benchmarks/ports/mobile.py flutter-ios
# With a signed archive and a compatible available model
gcloud firebase test ios run --type=game-loop --app=build/ports/native.ipa \
  --device=model=iphone16pro,version=18.3,locale=en,orientation=portrait \
  --timeout=3m --no-record-video
```

The two apps write JSON to Documents/GameLoopResults and signal completion through Firebase's game loop URL. See the [iOS instructions](https://firebase.google.com/docs/test-lab/ios/run-game-loop-test) and [Android instructions](https://firebase.google.com/docs/test-lab/android/run-game-loop-test).

## NVIDIA L4

This is a different experiment using four procedural CUDA frames, one GPU and no image export in the timer. It uses the same unguarded ordinary Gaussian residual and RGBA8 field as the earlier CUDA study. It does not test the matched residual's cancellation property. Fitted and plain drawing use the same float4 knot storage and one hardware-linear sample per output pixel. The full-resolution reference is computed separately.

```sh
cd benchmarks/cuda
nvcc -O3 -std=c++17 -arch=sm_89 knots_bench.cu -o /tmp/knots_bench
/tmp/knots_bench
```

The [recorded run](../results/ports/l4.txt) used one L4 in Google Cloud Run, driver 580.196.07 and CUDA 12.4.131. Each of 12 methods uses 16 warmups and 100 measured iterations with shuffled order and four rotating sources. CUDA events include reduction, filtering, any additional knot pass and writing the final 3840×2160 image. After timing, each output is compared to the full reference and to its own sampler's cubic output at all RGB pixels.
