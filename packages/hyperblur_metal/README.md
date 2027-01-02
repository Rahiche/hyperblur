# HyperBlur Metal for Flutter

Use the Metal Lab kernels with a Flutter `Texture` on Apple devices. A second API applies a related multiscale filter to a Flutter widget using runtime shaders. This optional package can be used independently of the main HyperBlur package.

[Example app](example/lib/main.dart) · [Measurements and raw samples](results/m3/REPORT.md) · [Rendered wipe](results/m3/preview.png)

## Choose a path

| Input | API | Best fit |
|---|---|---|
| Bundled image | `HyperBlurMetalImage.asset` | An image with changing blur strength on iOS or macOS |
| Decoded image, asset or RGBA8 pixels | `HyperBlurMetalController` | Repeated GPU panning and blurring of one uploaded image |
| Flutter subtree | `HyperBlurFilter` | Text, drawings and photos painted together by Flutter |
| Flutter canvas | `HyperBlurPainter` | A custom painter that already has a `ui.Image` |

The native texture was fastest of the three native filters on the test Mac. In a separate Flutter canvas test the runtime shader took longer than `ImageFilter.blur` in all six cases. Use Flutter's built-in blur for ordinary child widgets if speed is the priority. The custom shader is useful when you want the wider blur profile and full pixel coverage of this approach.

## Add to an app

Use Flutter 3.47 or later with Dart 3.13 or later. Set the app's deployment target to iOS 15 or macOS 12 or newer. The native plugin requires an Apple GPU supporting the Metal Apple4 family. It includes Swift Package Manager and CocoaPods definitions. The release builds here used Swift Package Manager.

Point the dependency at this directory. For example, with your app next to the HyperBlur checkout, these entries go in your app's pubspec.

```yaml
dependencies:
  flutter:
    sdk: flutter
  hyperblur_metal:
    path: ../HyperBlur/packages/hyperblur_metal

flutter:
  assets:
    - assets/city.jpg
```

Run `flutter pub get` and rebuild the app so Flutter registers the plugin. The package declares its own shaders.

```dart
import 'package:flutter/material.dart';
import 'package:hyperblur_metal/hyperblur_metal.dart';

Widget city(double strength) => SizedBox(
  width: 360,
  height: 220,
  child: HyperBlurMetalImage.asset(
    'assets/city.jpg',
    strength: strength, // 12–80 pixels of the decoded source
    targetWidth: 1920,
    fit: BoxFit.cover,
    placeholder: const ColoredBox(color: Colors.black12),
    errorBuilder: (context, error) =>
        Image.asset('assets/city.jpg', fit: BoxFit.cover),
  ),
);
```

Changing just `strength` keeps the source on the GPU. The widget coalesces slider changes and disposes the texture when removed. The asset decoder uses the first frame. At the same display size, increasing the decoded width reduces how far a fixed blur spreads on screen.

### Control the texture directly

```dart
final controller = await HyperBlurMetalController.fromImage(image, strength: 32);
final view = controller.view(fit: BoxFit.contain); // Put in bounded layout.

// Await each update. Positive x moves the sampling window to the right.
final gpuMs = await controller.render(
  strength: 48,
  offset: const Offset(12, 0),
);

// Remove the view before releasing the texture.
await controller.dispose();
```

The caller owns the original `ui.Image`. Construction reads it once into premultiplied RGBA8 and uploads the source into private GPU storage. Use `fromRgba` for an existing tightly packed byte buffer or `fromAsset` to decode a bundled image. Each render sends small parameters over the channel. The worker updates a pooled BGRA8 Core Video surface and publishes it to the texture registry. The GPU time covers the optional pan and blur. The returned future also waits for the native reply. Flutter still needs to composite and present the texture.

Use one controller per resident source. Recreating a controller for every video or animation frame incurs a readback and upload for every frame when using `fromImage`. The measured median setup from an existing image, including the first rendered texture with a warm engine, was 9.29 ms at 1080p and 29.74 ms at 4K. Decoding, shader compilation and display can add further cost. `readRgba()` is for export and diagnostics.

### Blur a live Flutter child

```dart
Widget soften(Widget child) => HyperBlurFilter(
  sigma: 16, // logical pixels
  child: child,
);
```

The widget uses `AnimatedSampler` from `flutter_shaders`. It captures the painted child at the device pixel ratio and applies four small image passes and a bilinear expansion. The shader source covers every input pixel, including fine features between the sample centers. Runtime shaders can work independently of the Apple plugin. The tested renderer was Impeller on macOS with Metal. Other Flutter backends and Android have not been validated here.

The shader is used when `sigma × devicePixelRatio` is 12–80. While loading, after a load failure or outside this interval, the widget uses `ImageFiltered` with the requested sigma. A change of renderer can change apparent softness. Zero or `enabled: false` passes the child through. Keep the child bounded. Platform views and external textures are unsuitable for this capture. Only the child is filtered. For a frosted panel, supply the background explicitly.

If a custom painter already has the image, load a `HyperBlurPainter` once, call `draw(canvas, image, destination, strength: 32)` from paint and dispose it with its owner. Strength here is in source pixels. This path avoids capturing an extra child layer.

## Run and verify

From this directory on an Apple silicon Mac with Flutter, Xcode and Python 3 installed, run the following commands.

```sh
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
(cd example && flutter run -d macos --release)
```

Drag the divider to inspect edges or double-tap to center it. Select **Motion**, switch scenes, load a photo, try **4K** or select **Flutter widget** to include the live text layer. **Run benchmark** times the three native filters at the chosen resolution and strength. The app pauses the preview during measurement. The GPU columns show median and p95. Total is median wall time through the Dart reply.

```sh
./benchmark.sh
(cd example && flutter build ios --release --no-codesign)
```

The benchmark creates a new timestamped directory under `build` with three run logs, environment, preview and report. To rebuild just the saved report, run `python3 report.py results/m3`. The iOS command checks the unsigned arm64 app build. For a physical iPhone select your signing team in the example's Xcode workspace before running it. No physical iPhone was available for testing.

### Building in a synced Documents folder

A file provider can attach Finder metadata to nested frameworks during an Xcode build. If signing reports “resource fork, Finder information, or similar detritus not allowed”, keep the source in place and direct the generated output to local storage. The delivered Documents copy already uses a local build directory. After a clean that removes the link, run these commands from the package directory with no existing example build directory.

```sh
mkdir -p "$HOME/Library/Developer/HyperBlur"
if [ ! -e example/build ] && [ ! -L example/build ]; then
  ln -s "$(mktemp -d "$HOME/Library/Developer/HyperBlur/FlutterBuild.XXXXXX")" example/build
fi
```

## What the measurements mean

* **Native.** The Swift and Metal filter sources match the Metal Lab core. Each frame pans the same source on the GPU, then runs HyperBlur, MPSImageGaussianBlur or GPU CIGaussianBlur with clamp boundaries. Every method writes a full-size BGRA8 surface. Core Image intermediate caching and color transforms are disabled. Input contents change each round. The order is randomized and balanced over every three rounds. After 12 warmups per method, each launch measures 60 frames per method per setting. The saved [M3 report](results/m3/REPORT.md) shows GPU and request-to-reply distributions, including p95 and per-run savings.
* **Canvas.** The [study](example/lib/study.dart) matches the measured 10–90% edge width of Flutter's built-in blur to the shader first. Using equal nominal sigma would give a much narrower built-in blur on this renderer. Order alternates in randomized pairs. Both versions draw the same two photos to full-resolution images, then read one dependent pixel to ensure GPU completion. The durations include scheduling and a readback fence. They exclude live widget capture. Comparing these times directly with the native GPU timer would mix different work.
* **Quality.** A 1025×513 step image checks softness and a translated frame checks for stale output. A translucent 137×71 image checks premultiplication and clamped borders at both ends of the supported range. At strength 16 the Flutter shader swept all integer phases of stripes with periods 4, 7, 8 and 15. The interior range stayed within one code value on each pattern. A tested three-pass box reduction varied from 105 to 114 on the seven-pixel pattern, so the shipped shader uses overlapping weighted reductions. The first pass uses weights [1,3,4,4,3,1]/16 per axis. The second uses [1,3,3,1]/8. The final two passes smooth along each axis on the reduced grid. The native kernel uses a wider first reduction, half-float intermediates after the first stage and a further refinement step.
* **Scope.** The included Tokyo and Alpine images come from the project's photo assets. Each is 1376×768, cropped and resampled before timing. 1080p and 4K refer to the actual input and output textures. This is an approximate SDR blur with clamp edges. Test smooth gradients for 8-bit banding and high-contrast details for slight differences in reconstruction. The timing results apply to this M3, software stack and workload. They do not predict displayed frame rates, iPhone performance or the cost of continually uploading new images.
