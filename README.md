# HyperBlur

Approximate wide-radius blur and frosted glass for Flutter. Capture one background, filter it at a reduced resolution and draw the result behind several panels. For many shapes with the same style, `HyperBlurPanelGroup` clips a single draw to their union.

[Usage](doc/USAGE.md) · [Performance results](https://github.com/Rahiche/hyperblur/blob/main/RESULTS.md) · [Measurements](doc/BENCHMARKS.md) · [4K and 1080p recordings](https://rahiche.github.io/hyperblur/demos.html) · [WebGL preview](https://rahiche.github.io/hyperblur/) · [Changelog](CHANGELOG.md)

## Try HyperBlur

The repository version is 0.3.0. To try this code from GitHub, add the following dependency and run `flutter pub get`. Pin a commit for reproducible builds.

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
| Full-size source or image processing | `sampleFullImage: true` or `HyperBlurPipeline.processImage` | Enables the complementary sampler on balanced and temporal 32×32 tiles. Costs a full-size input. |
| Tiny highlights, grids or thin details | `HyperBlurTier.exact` in the scope or pipeline | Dense source coverage. The reconstructed Gaussian is approximate. |

The complementary sampler covers every row and column of a 32×32 tile using sixteen 2×2 footprints. It integrates cubic polynomials exactly on a complete tile. A matched residual filter cancels the repeating phase pattern for a restricted class of periodic inputs. **Sparse sampling can still miss isolated points and alias detailed textures.** The [benchmark guide](https://github.com/Rahiche/hyperblur/blob/main/RESULTS.md) gives the proof, a counterexample, and an error budget.

## What we measured

* On one M3 Flutter profile run with 32 non-overlapping panels, median raster duration was 1.53 ms for a balanced batch, 1.50 ms for a full-capture batch, 1.64 ms for grouped Flutter filters and 9.98 ms for separate balanced cards. Simpler Flutter alternatives won some smaller cases.
* In a separate native M3 test, reconstructing a 3840×2160 image at σ=64 took 0.966 ms for the guarded complementary method, 1.266 ms for guarded dense and 1.534 ms for Apple MPS. The dense path and MPS scored higher on image quality. Generating only the proposed method's coarse field took 0.150 ms.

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
