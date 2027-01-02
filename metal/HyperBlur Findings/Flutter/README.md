# A Flutter framework experiment

The local fork lives at `${HOME}/Library/Developer/HyperBlur/FlutterWide/flutter` on branch `hyperblur-wide`. It uses Flutter 3.47.5 at 6a19cca56475dbfba1478ee68d7bd0c2ef891da1 and the matching stock Impeller Metal engine. No changes were made to the installed SDK. The source changes are local and uncommitted. The portable patch includes both shaders, the framework painting API, the MIT notice and the Flutter tool change that compiles and bundles them.

## When to use it

Use the experimental API with an existing SDR image to test wide, approximate blur at strength 48 through 64 in source pixels. Edges are clamped. Input ownership stays with the caller. Exported through Flutter painting, it needs no plugin, app shader assets or Swift code. In this prototype every app built by the fork carries both shaders. Avoid shipping the fork solely to gain speed. The same Weave Live path is available in the HyperBlur package.

```dart
import 'dart:ui' as ui;
import 'package:flutter/painting.dart';

// Initialize once outside paint, after binding initialization.
final blur = await WideImageBlur.load(sigma: 64);
// In a painter, for each input image:
blur.draw(canvas, image); // optionally pass destination: aRect
// In the owning object's dispose method:
blur.dispose();
```

Full-coverage, 1:1 images on Impeller use a combined paint with two shader stages and linear expansion. Transforms and partial clips use a small padded intermediate. Other renderers may need two intermediates. The standalone example intentionally uses a clipped wipe, which exercises the fallback. The timed benchmark uses full-screen paints. The engine implementation of ImageFilter.blur is unchanged. No general child capture, backdrop or arbitrary-radius substitution is implied.

## Findings on one Apple M3

Flutter profile mode, Impeller Metal, animated city, identical 162-pixel measured 10–90% edge width for all four methods. Both HyperBlur paths use strength 64. The two built-in methods were calibrated to sigma 110.8553 on this device and scene. Each resolution has three launches, 72 matched blocks and 288 measured frames per method. Each method gets 20 initial warmups. Each block draws the same five poses in randomized method order and drops the first after switching. All 72 blocks survived the submission checks at each resolution.

| Method | 1080p GPU median / p95 (ms) | 4K GPU median / p95 (ms) | 4K paired saving by fork (ms) | Fork wins |
|---|---:|---:|---:|---:|
| Framework WideImageBlur | 4.842 / 9.323 | 14.686 / 15.325 | — | — |
| Weave Live package | 5.062 / 9.321 | 14.644 / 15.308 | −0.025 | 33/72 |
| Flutter blur on image | 5.012 / 9.343 | 14.858 / 15.413 | +0.188 | 47/72 |
| Flutter direct scene paint | 4.560 / 9.150 | 14.577 / 15.256 | −0.085 | 31/72 |

The timing covers the first GPU start through the last GPU completion for a Flutter frame, including gaps, the scene and final paint. It excludes physical display. A benchmark-only native observer tracks completed Metal buffers in the runner. The public framework feature and example have no such observer. The image-based paths create a fresh full-size snapshot each frame. Direct Flutter paint can avoid it. The original four-snapshot runtime painter is a separate implementation in packages/hyperblur_metal and was slower than stock Flutter on all six prior canvas cases.

The paired column takes the median of within-block differences of four-frame medians. A positive value favors the fork. Raw columns pool frames, so separate median subtraction gives a different answer. Launch-to-launch variation is substantial, particularly at 1080p. The 4K advantage over image blur reversed in one of three launches. The experiment does not show a reliable gain over the package or direct Flutter paint.

Across four moving fine patterns and 32 integer offsets at 1080p, peak tracked changes were 1/255 in both HyperBlur paths, 32/255 with built-in image blur, and 0/255 with direct paint. This is a stress check on selected patterns. It does not establish superiority on all images.

## Reproduce locally

Use the local fork below or apply Flutter-3.47.5.patch to a fresh checkout at the updated implementation above before first running its tools. For an existing checkout of the fork, skip patching. Use a separate working directory for each rerun. The SDK is already installed and the example is in its sibling directory.

```sh
export PATH="${HOME}/Library/Developer/HyperBlur/FlutterWide/flutter/bin:$PATH"
cd ${HOME}/Library/Developer/HyperBlur/FlutterWide/example
flutter test
flutter run -d macos --release
```

To recreate the standalone project from the small Example folder, use `flutter create --platforms=macos,ios --project-name wide_example --no-pub demo` and copy the contents of Example into demo before running flutter pub get. For the raw results use Python 3.10+ from this report folder.

```sh
python3 summarize.py Measurements
```

For a fresh timed run, copy lab.py, measure.sh and summarize.py to an empty directory. The benchmark adapter takes the original HyperBlur project folder and copies only the required sources, shaders, sample photos and benchmark runner into local build storage. It adds the SDK variant alongside the existing controls. Make sure Flutter dependencies are cached before the offline build and keep other GPU workloads closed.

```sh
python3 lab.py ${HYPERBLUR_ROOT}
python3 lab/benchmarks/weave/run.py build
bash measure.sh
python3 summarize.py
```

See [Flutter fragment shaders](https://docs.flutter.dev/ui/design/graphics/fragment-shaders), [ImageFilter.shader](https://api.flutter.dev/flutter/dart-ui/ImageFilter/ImageFilter.shader.html) and the [Impeller Gaussian blur implementation at the tested revision](https://github.com/flutter/flutter/blob/6a19cca56475dbfba1478ee68d7bd0c2ef891da1/engine/src/flutter/impeller/entity/contents/filters/gaussian_blur_filter_contents.cc).
