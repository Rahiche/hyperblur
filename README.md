# HyperBlur

Approximate wide-radius blur and frosted glass for Flutter. Capture one background, filter it at a reduced resolution and draw the result behind several panels. For many shapes with the same style, `HyperBlurPanelGroup` clips a single draw to their union.

[Usage](doc/USAGE.md) · [Performance results](https://github.com/Rahiche/hyperblur/blob/main/RESULTS.md) · [Measurements](doc/BENCHMARKS.md) · [4K and 1080p recordings](https://rahiche.github.io/hyperblur/demos.html) · [WebGL preview](https://rahiche.github.io/hyperblur/) · [Changelog](CHANGELOG.md)

[Compare live scrolling feeds and decoded video](https://rahiche.github.io/hyperblur/benchmarks.html#stream) · [Watch Field notes](https://rahiche.github.io/hyperblur/demos.html?clip=feed-rows) · [Use the experimental stream API](doc/USAGE.md#changing-backgrounds)

[Play a hardware-decoded video in Flutter](doc/USAGE.md#hardware-decoded-video) · [Run the example](example/lib/video.dart) · [Compare native render and playback on six phones](https://rahiche.github.io/hyperblur/benchmarks.html#decoder)

[Use Flutter’s `video_player` with HyperBlur](packages/hyperblur_video_player) · [Compare frame preparation, requests and Flutter frame times](https://rahiche.github.io/hyperblur/benchmarks.html#playback)

[Watch the morphing glass demo on macOS](https://rahiche.github.io/hyperblur/demos.html?clip=live-orbit-full) · [Compare native app timings](https://rahiche.github.io/hyperblur/benchmarks.html#particles) · [Run it locally](https://github.com/Rahiche/hyperblur/tree/main/benchmarks/live)

[Watch 100 merging drops](https://rahiche.github.io/hyperblur/demos.html?clip=live-depth) · [Measure the blur’s share of a frame on Android and macOS](https://rahiche.github.io/hyperblur/benchmarks.html#focus) · [Run the experiment](benchmarks/focus)

[Try the interactive blur comparison](https://rahiche.github.io/hyperblur/levels.html) · [Continuous blur widths](https://rahiche.github.io/hyperblur/benchmarks.html#levels) · [Integer proofs and native GPU runs](benchmarks/scale)

For continuously varying blur from 48 to 104 physical pixels, the [benchmark guide](RESULTS.md#711-fewer-levels-for-continuous-blur) proves that **five stored levels are necessary and sufficient** to stay within two color codes of either tested target on the same reduced input, when mixing adjacent levels by variance. Storing unmodified filters takes seven. This saves space and filter work. Frame-rate gains depend on the renderer.

[Move a pattern and test for shimmer](https://rahiche.github.io/hyperblur/benchmarks.html#tracking) · [Watch the changing widths](https://rahiche.github.io/hyperblur/demos.html?clip=depth-five) · [Compare five-level filters on three devices](https://rahiche.github.io/hyperblur/benchmarks.html#continuous)

[Compare the experimental samplers](https://rahiche.github.io/hyperblur/benchmarks.html#sparse) · [Watch Minimax glass](https://rahiche.github.io/hyperblur/demos.html?clip=minimax-glass) · [Use a local atlas](doc/USAGE.md#small-panels-and-experimental-sampling)

For a toolbar or compact panel, start with dense blur and `processRegion`. It keeps the full-size source and reduces the area filtered. For known smooth backgrounds, `HyperBlurAtlasPipeline.experimental` offers four sparse patterns. The minimax layout reduced brightness changes on moving checks by 37–42% versus spectral sampling on three devices. All sparse layouts can flash on matching textures. Live Flutter speedups varied.

[Explore scrolling costs](https://rahiche.github.io/hyperblur/benchmarks.html#updates) · [Watch reused glass](https://rahiche.github.io/hyperblur/demos.html?clip=city-lights) · [Compare fresh glass](https://rahiche.github.io/hyperblur/demos.html?clip=city-fresh)

With reliable source damage, [HyperBlurAtlasCache](doc/USAGE.md#reusing-a-dense-atlas-across-local-edits) can skip changes whose influence is small. Its default tolerance is zero. Real-device gains were modest with a matched Flutter control. For known whole-pixel scrolling, the separate [Metal kernels](native/metal) reuse exact block sums. They matched the fresh integer output in our 4K M3 tests. [Read the assumptions and CPU results](RESULTS.md#718-exact-transport-of-block-sums).

For a rigid integer pan, [HyperBlurPanCache](doc/USAGE.md#panning-a-full-size-background) can reuse the first reduction while refreshing exposed edges. The midpoint mode bounds errors from partial strips. A separate native M3 test used about a third less GPU time than fresh dense blur, with similar speeds for simpler history methods. The Flutter Mac app saved raster time in two sessions. Neither Android device showed a reliable frame-rate improvement. [Explore the limits](https://rahiche.github.io/hyperblur/benchmarks.html#transport) · [Watch the pan](https://rahiche.github.io/hyperblur/demos.html?clip=skyline-midpoint)

For a reveal between two fixed images, [HyperBlurBlend](doc/USAGE.md#animating-a-transition-between-two-layers) draws both full-size layers directly. In one Galaxy A05s session with 100 moving drops it reached 79.4 app frames/s versus 33.0 with a matched Flutter grid. Other direct shortcuts were about as fast. Both Pixels were already near their display limits. [Compare four phones](https://rahiche.github.io/hyperblur/benchmarks.html#blend) · [Watch Afterglow](https://rahiche.github.io/hyperblur/demos.html?clip=blend-project) · [Why five values?](RESULTS.md#724-how-many-values-must-a-moving-blend-retain)

## Try HyperBlur

The repository version is 0.4.0. To try this code from GitHub, add the following dependency and run `flutter pub get`. Pin a commit for reproducible builds.

```yaml
dependencies:
  hyperblur:
    git:
      url: https://github.com/Rahiche/hyperblur.git
      ref: main
```

```dart
import 'package:flutter/material.dart';
import 'package:hyperblur/hyperblur.dart';

Widget glass(Widget background) {
  return HyperBlurScope(
    sigma: 32, // logical pixels
    background: SizedBox.expand(child: background),
    overlay: const Center(
      child: HyperBlurCard(child: Text('Now playing')),
    ),
  );
}
```

Give the scope bounded space. The scope captures the named background after paint. A later frame displays the new field. For a continuously changing background, enable `updateEveryFrame` or request captures with a controller.

## Choose a rendering path

| Use case | Starting point | Tradeoff |
|---|---|---|
| One backdrop | `HyperBlur` or `HyperBlurGlass` | Uses Flutter's backdrop filtering. Wide radii use engine blur by default. |
| Several glass cards | `HyperBlurScope` with `HyperBlurCard` | Shared capture. Each card still incurs clipping and drawing work. |
| Many same-style shapes | `HyperBlurPanelGroup` in a scope | A single clipped surface. Lay out text and controls above it. |
| Multiple strengths on one image | [HyperBlurAtlasPipeline](doc/USAGE.md#several-strengths-on-the-same-image) | One to eight levels with σ 48–104 physical pixels. Use dense reduction for fine detail. |
| Full-size source or image processing | `sampleFullImage: true` or `HyperBlurPipeline.processImage` | Enables the complementary sampler on balanced and temporal 32×32 tiles. Costs a full-size input. |
| Tiny highlights, grids or thin details | `HyperBlurTier.exact` in the scope or pipeline | Dense source coverage. The reconstructed Gaussian is approximate. |

The complementary sampler covers every row and column of a 32×32 tile using sixteen 2×2 footprints. It integrates cubic polynomials exactly on a complete tile. A matched residual filter cancels the repeating phase pattern for a restricted class of periodic inputs. **Sparse sampling can still miss isolated points and alias detailed textures.** The [benchmark guide](https://github.com/Rahiche/hyperblur/blob/main/RESULTS.md) gives the proof, a counterexample, and an error budget.

Version 0.4 adds two independent options for scale 32. Use `sampling: HyperBlurSampling.spectral` with full capture to try the alternative layout. Use `reconstruction: HyperBlurReconstruction.fitted` to preserve local average brightness with a smaller intermediate texture than the 4× cache. Both are opt-in. See the [sampling guide](doc/USAGE.md#sampling-and-reconstruction) and [motion tests](https://github.com/Rahiche/hyperblur/blob/main/RESULTS.md#73-motion-and-smoothness).

## What we measured

* In the [morphing glass app](https://rahiche.github.io/hyperblur/benchmarks.html#particles), every method used the current full-resolution image. On one M3 at 4K, the package's spectral sampler with cubic reconstruction used 45–48% less median raster time than a single shared Flutter blur across three scenes. Both reached about 60 app frames/s. The UI stage took longer than rasterization. Fitted reconstruction was slower in this app.
* In [calibrated full-image exports](https://rahiche.github.io/hyperblur/benchmarks.html#exports), Flutter's own filter beat both package methods on the M3 and a physical Pixel 9 Pro. In the cubic session at 4K, Flutter took 8.55 ms versus 14.59 ms on the Mac, and 54.12 ms versus 69.88 ms on the Pixel. The study also covers SwiftUI, Core Image, native Android and Chrome Canvas. The iOS numbers are simulator-only.
* On one M3 Flutter profile run with 32 non-overlapping panels, median raster duration was 1.53 ms for a balanced batch, 1.50 ms for a full-capture batch, 1.64 ms for grouped Flutter filters and 9.98 ms for separate balanced cards. Simpler Flutter alternatives won some smaller cases.
* In a separate native M3 test, reconstructing a 3840×2160 image at σ=64 took 0.966 ms for the guarded complementary method, 1.266 ms for guarded dense and 1.534 ms for Apple MPS. The dense path and MPS scored higher on image quality. Generating only the proposed method's coarse field took 0.150 ms.
* A follow-up native Metal run at 4K measured 0.510 ms with fitted spectral reconstruction, 0.503 ms with fitted bit reversal, 0.761 ms with fitted dense reduction and 1.116 ms with MPS. Session timings varied. The fitted layout had smaller frame-to-frame changes on our moving interface than some sparse alternatives, while dense reduction was steadier.
* On an NVIDIA L4, spectral fitted drawing took 0.177 ms for full 4K output versus 0.330 ms for direct cubic. Plain interpolation took 0.175 ms. The correction reduced mean disagreement with cubic by 61% on four synthetic inputs. [CUDA samples](https://github.com/Rahiche/hyperblur/blob/main/benchmarks/results/ports/l4.txt)
* A [standalone CPU prototype](https://github.com/Rahiche/hyperblur/tree/main/benchmarks/cpu) on one M3 thread took 2.13 ms at 4K versus 6.48 ms with direct cubic drawing. On x86-64 the fitted path took 6.85 ms on Linux and 7.31 ms on Windows, roughly 3.1 times as fast as direct cubic in both runs. Flutter does not use this prototype.

These are workload-specific measurements. They do not establish phone frame rates or power savings. See the [method, raw data and limitations](doc/BENCHMARKS.md). The Flutter package uses Dart and runtime shaders. The native labs are separate implementations.

## Develop

Use Dart 3.8 or later and Flutter 3.35 or later for the package. The optional macOS demo has a newer Dart SDK requirement.

```sh
flutter pub get
(cd example && flutter pub get)
(cd apps/flutter_demo && flutter pub get)
flutter analyze --no-pub
flutter test --no-pub
python3 benchmarks/validate.py
```

The [example](example/lib/main.dart) demonstrates drag, tier and capture controls. [MIT license](LICENSE).
