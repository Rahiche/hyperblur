# Using HyperBlur

## Widget selection

`HyperBlur` clips and filters the backdrop behind its child. `HyperBlurGlass` adds panel styling. Without a scope, the engine blur is the default above six **physical** pixels. Supported backends can use a small deterministic shader below that threshold, a two-pass approximation with `separable: true`, or a sparse wide-radius shader with `allowStochasticSinglePass: true`. Temporal history needs a scope or pipeline. Standalone tiers have different sample budgets. A standalone `exact` setting does not force dense convolution.

In a `HyperBlurScope`, cards sample one named background. A positive enabled `HyperBlur` inside it takes the scope's sigma, tier and color treatment. This also applies to `HyperBlurGlass`. No panel sees the contents of another panel through the shared field. Use ordinary backdrop filters if the foreground must be part of a later blur. For compatible non-overlapping filters, compare Flutter's [BackdropGroup](https://api.flutter.dev/flutter/widgets/BackdropFilter-class.html).

## Batch several panels

```dart
Widget panels(Widget scene) {
  return HyperBlurScope(
    background: scene,
    sigma: 32,
    updateEveryFrame: true,
    sampleFullImage: true,
    overlay: Stack(
      fit: StackFit.expand,
      children: [
        HyperBlurPanelGroup(
          regions: [
            RRect.fromRectAndRadius(
              const Rect.fromLTWH(16, 24, 156, 92), const Radius.circular(20)),
            RRect.fromRectAndRadius(
              const Rect.fromLTWH(184, 24, 156, 92), const Radius.circular(20)),
          ],
          tintColor: Colors.white,
          tintStrength: 0.12,
        ),
        const Positioned(left: 32, top: 48, child: Text('Morning')),
        const Positioned(left: 200, top: 48, child: Text('Evening')),
      ],
    ),
  );
}
```

Coordinates are logical pixels relative to the group. The group ignores pointer input. Overlap is filled once. Both the background and the group should fill the same bounded viewport. A union clip saves per-panel drawing overhead but can still shade a large bounding box. Use individual cards for different padding, borders or styling. Position changes must repaint the corresponding panel. The mapping handles affine transforms when painted. Perspective and independently cached compositor transforms are outside that model.

## Capture and quality

Let S be the coarse stride returned by `HyperBlurMath.scaleForSigma`. Scope sigma is multiplied by the device pixel ratio, then clamped to 1–512 physical pixels. The grid dimensions round up. At DPR 2 and sigma 32 logical pixels the physical sigma is 64 and S=32.

| Tier | Default scope raster scale at S=32 | Full image at S=32 |
|---|---:|---|
| fast | DPR / 32 | One source pixel per row and column |
| balanced | DPR / 8, then 4×4 reduction | Sixteen complementary 2×2 blocks |
| temporal | Same as balanced, then history | Balanced plus history |
| exact | DPR, then dense reduction | All source pixels by staged reduction |

A reduced raster may lose hairlines before the filter runs. The mathematical sampling guarantees require the full-image route. `sampleFullImage: true` captures at DPR and enables two extra coarse cells per side at S=32. Only balanced and temporal use the phase-matched sampler. At other scales the pipeline uses small dense stages or stratified permutations. At low sigma the grid can approach full resolution. Every stage creates an image. `grid.memoryBytes` estimates one unpadded RGBA8 field and excludes capture, guard, intermediate images, history, rendering surfaces and driver overhead.

For fine text, point highlights or repeated textures try dense reduction first. This still uses a box model, finite residual and cubic reconstruction. The scope operates on premultiplied display-space samples. It does not promise HDR preservation. The explicit image route can perform sRGB decoding and re-encoding. The two color treatments can differ visibly.

## Sampling and reconstruction

At stride 32, these two options can be used separately in a scope or in `processImage`.

```dart
HyperBlurScope(
  sigma: 32, // 64 physical pixels at DPR 2
  sampleFullImage: true,
  sampling: HyperBlurSampling.spectral,
  reconstruction: HyperBlurReconstruction.fitted,
  background: background,
  overlay: panels,
)
```

* The default `complementary` placement and optional `spectral` placement apply to balanced and temporal full images. The second one keeps the same sample count. Changing the placement resets history. Both can alias textures deliberately aligned to their samples.
* The default `cubic` mode draws from the original field. The `cached` mode stores a four-times finer cubic grid along each axis. The `fitted` mode stores two curvature-corrected knots per cell plus a final endpoint along each axis. The latter two modes use bilinear display. They require extra storage and one extra pass after temporal blending. Small cards may cost more. Other grid scales fall back to cubic.
* For a field with guard included and size W×H, the cached texture is 4W×4H and the fitted texture is (2W+1)×(2H+1). `HyperBlurImage.fromField` applies the correct mapping. If you paint a custom texture, multiply a physical source coordinate by `field.subdivisions / field.grid.scale` and add `field.textureOrigin` before normalizing by the actual image dimensions.
* The fitted method preserves aligned 16-pixel segment means before rounding at stride 32. Resizing, subpixel translations, display encoding and quantization change that comparison. Measure on your own target and use dense reduction for thin repeated structures.

## Refresh and motion

Static scopes refresh when the background widget is replaced, size, DPR or filtering properties change, or a scroll notification arrives. A child repaint without a widget replacement may need `controller.markNeedsCapture()`. A capture reads a repaint boundary after paint and appears on a subsequent frame. An initial tint can be visible while assets load. Platform views and external textures may be absent from a Flutter capture.

* Use `updateEveryFrame: true` for animated scenes. `captureStride: 2` samples alternate ticker frames. Explicit invalidations can trigger additional captures.
* Keep one `HyperBlurScopeController` in state and dispose it when finished. Pass a logical offset to `markNeedsCapture` to indicate where to look in the previous frame. If content moves up by 6 pixels, pass `const Offset(0, 6)`. With a controller attached you supply the offset. Without one the first scrollable's update notifications supply it.
* Temporal filtering reprojects with a single shift, clamps history against a 3×3 neighborhood, then mixes in the current frame with default weight 0.22. This can trail independently moving objects. The simple lag helper uses the magnitude of the per-capture displacement and a heuristic threshold of 0.15. It does not predict clamping or occlusion.
* Recreate the scope with a new key at a scene cut if content changes without replacing the background widget. Prefer a non-temporal tier when tracking is unreliable.

## Existing images

Call after the Flutter binding is initialized. Retain one pipeline per input sequence.

```dart
final pipeline = HyperBlurPipeline();

Future<HyperBlurCoarseField> filter(ui.Image source) async {
  await HyperBlurShaders.warmUp(strict: true);
  return pipeline.processImage(
    source,
    sigma: 64, // physical pixels
    linearLight: true,
    preserveEdges: true,
  )!;
}

// In a bounded layout
Widget showField(HyperBlurCoarseField field) =>
    SizedBox.expand(child: HyperBlurImage.fromField(field));
```

Import `dart:ui` as `ui` along with Material and the package. The caller owns the input and the returned field. Dispose the old field after its final paint, reset history on scene cuts and dispose the pipeline when it is no longer needed. The optional edge guard changes the returned texture dimensions. `fromField` accounts for the guard, fractional end tile and color encoding. `shiftPixels` for this API is in physical pixels.

`warmUp(strict: true)` reports missing shader assets. Ordinary loading permits fallback and retries failed loads. The pipeline returns null if required shader programs are unavailable or the pipeline was disposed. The scope can fall back to engine backdrop blur if loading fails. A fallback can have different tint, clipping and performance. Validate on each target backend.

## Several strengths on the same image

Use `HyperBlurAtlasPipeline` with a caller-owned full-size `ui.Image`. Filter once for each new background. Retain the resulting atlas while only the glass moves. Widths are standard deviations in **physical source pixels**, from 48 through 104 inclusive. Supply one to eight values. The example opts into all-pixel reduction to protect repeating textures.

```dart
final levels = HyperBlurAtlasPipeline([48, 64, 88, 104], dense: true);

// After initializing the Flutter binding, before painting
await HyperBlurShaders.warmUp(strict: true);
final atlas = levels.processImage(source)!;

// In a CustomPainter, with the unfiltered background already drawn
final whole = ui.Offset.zero & size;
canvas.save();
canvas.clipPath(outlines);
atlas.drawRegions(canvas, whole, [
  (level: 0, bounds: leftPanel),
  (level: 3, bounds: rightPanel),
]);
canvas.restore();
```

Here `outlines` is the union of the panels. Give each panel a disjoint bounding rectangle in canvas coordinates. Keep the destination equal to the entire background. For intersecting bounds, clip each object separately and call `drawLevel(canvas, level, whole)` in paint order. With an opaque background and strictly increasing strengths, `drawOpaqueRegions` takes records such as `(sigma: 70.0, bounds: leftPanel)` and interpolates neighboring levels by variance. That option uses up to two draws. It is independent of the fixed-level benchmark.

The atlas uses premultiplied display-space color, bilinear reconstruction and a 32-pixel grid. The default sparse mode can flash on detail aligned to its sampling pattern. Use `dense: true` for text, fine structure or unknown inputs and measure it on the target device. Both modes use a full-size source. The pipeline owns its shaders, the caller owns the source and returned atlas. Dispose each after its last use. Loading failure or a disposed pipeline returns null. See the [runnable example](../benchmarks/focus).

### Animating individual widths

For **opaque** sources, create a fitted bank once and reuse it. This constructor defaults to dense reduction. Vary the desired width on every frame without refiltering a static background.

```dart
final pipeline = HyperBlurAtlasPipeline.continuous(levels: 5);
// After shader warm-up, once per new full-size background
final atlas = pipeline.processImage(source)!;
// In paint, with progress between 0 and 1
canvas.save();
canvas.clipPath(outlines);
atlas.drawOpaqueRegions(canvas, ui.Offset.zero & size, [
  (sigma: 48.0 + 56.0 * progress, bounds: leftPanel),
  (sigma: 104.0 - 56.0 * progress, bounds: rightPanel),
]);
canvas.restore();
```

Choose 7 levels (default), 5 or 4. In the [model](../benchmarks/scale), their worst interpolation errors are bounded by 1, 2 or 4 codes per channel respectively. This compares against directly filtering the same reduced image at the requested width. The proof includes blend-weight rounding. GPU and texture rounding can add error. The stored widths are intentionally uneven. Use the width API for animation. Keep the same ownership and disjoint bounds rules as above.

For a normalized Gaussian target truncated to ±11 grid cells, pass `truncatedGaussian: true` to `HyperBlurAtlasPipeline.continuous`. This fits a second set of levels with the same error limits. The default phase-balanced target assigns equal weight to each residue class. The Gaussian target lacks that periodic cancellation. Keep dense reduction enabled.

For a two-pass dense reduction, opt in with `bilinearReduction: true`. It averages 8×8 blocks followed by 4×4 blocks using bilinear samples. The default uses three passes with explicit reads. Rounding can differ. The option requires runtime shader support for `setImageSampler` with `filterQuality`, tested here on Flutter 3.47.5. Older SDKs fall back to the explicit path. Check `pipeline.usedBilinearReduction` after processing. The original image remains full size in either case.

For fine structures in motion, try `HyperBlurAtlasPipeline.continuous(levels: 5, overlap: HyperBlurOverlap.fitted)`. The overlap modes use bilinear dense reduction automatically on supported runtimes. The last pass overlaps neighboring averages. Both `.tent` and `.fitted` add 96 square pixels to the average per-axis variance, widening a nominal σ of 48 to about 49. They have similar motion behavior in the [tracking test](https://rahiche.github.io/hyperblur/benchmarks.html#tracking). The fitted coefficients target the five-level phase-balanced bank. The interpolation bound still compares filters on the same reduced input. Sparse reduction ignores the overlap option. On a runtime without the required sampler support, `usedBilinearReduction` is false and dense reduction uses nonoverlapping boxes.

An external renderer can supply its own packed image with `HyperBlurAtlas.fromGuardedImage`. Each level occupies a strip of ⌈width/32⌉ + 4 by ⌈height/32⌉ + 4 pixels, using two clamped guard cells on all sides. Stack strips vertically in the order of the supplied widths. The constructor checks dimensions. Filtering, registration and color handling remain the caller's responsibility. A successful construction transfers image ownership to the atlas. Use `image.clone()` for an independent handle.

### Small panels and experimental sampling

For a toolbar, prepare only the neighborhood that affects it. Keep the input at its original resolution. The region uses **physical source pixels**. Draw with the full background destination in canvas units. When several panels are near each other, pass a bounding rectangle containing all of them. The returned atlas automatically clips to its visible `coverage`.

```dart
await HyperBlurShaders.warmUp();
final pipeline = HyperBlurAtlasPipeline.continuous(
  levels: 5,
  bilinearReduction: true,
);
// Each time the image or panel coverage changes
final bounds = ui.Rect.fromLTWH(0, 0, source.width.toDouble(), source.height / 8);
final atlas = pipeline.processRegion(source, bounds);
if (atlas != null) {
  atlas.drawLevel(canvas, 2, ui.Offset.zero & size);
  atlas.dispose();
}
// When the pipeline is no longer needed
pipeline.dispose();
```

The method keeps the sampling grid aligned to the original image, including the filter neighborhood at the panel edges. A compact atlas can save work when the area is small relative to the background. For widely dispersed surfaces or glass moving over a static image, it may be cheaper to reuse a full atlas.

For a controlled scene with broad gradients or large, softly shaded shapes, compare this constructor with the dense one above. Both work with `processImage` and `processRegion`.

```dart
final pipeline = HyperBlurAtlasPipeline.experimental(
  levels: 5,
  pattern: HyperBlurSparsePattern.minimax,
);
```

* `minimax` uses 16 bilinear reads and minimizes a worst-case error bound for smooth shading in the [specified permutation family](../RESULTS.md#715-sparse-sampling-with-a-sharp-smoothness-bound).
* `shuffled` (experimental constructor default) moves the 16 sample locations between tiles. It keeps the same positions across frames.
* `spectral` uses the footprints of the older spectral path with one linear lookup per 2×2 block.
* `eight` uses only eight lookups. Even thin horizontal and vertical lines can disappear.

Call `HyperBlurShaders.warmUp()` first. Check `pipeline.usedSparsePattern` after processing. It is null before use and on the dense fallback when the runtime lacks filtered shader samplers or the asset is missing. As with other pipelines, a missing required shader can produce a null atlas.

**Avoid sparse modes for unknown input, moving text or repeating detail.** A matching pattern can flash between black and white. The [interactive comparison](https://rahiche.github.io/hyperblur/benchmarks.html#sparse) lets you inspect one-pixel movement without autoplay. Measure whole frames on target devices before adopting a mode.

### Reusing a dense atlas across local edits

Call `await HyperBlurShaders.warmUp()` once. Create a cache per source sequence, keep it between frames, and call `cache.dispose()` when finished. The renderer must know which pixels changed, including where an object used to be, antialiasing and any shadows. Use physical source pixels. Moving glass on top of an unchanged background has empty source damage.

```dart
final cache = HyperBlurAtlasCache(levels: 5, tolerance: 2);

void drawGlass(ui.Canvas canvas, ui.Image current, ui.Rect destination,
    ui.Rect panel, List<ui.Rect>? changes) {
  final atlas = changes == null
      ? cache.update(current) // Unknown damage forces a fresh blur.
      : cache.updateRegions(current, changes);
  if (atlas == null) return; // Use your regular fallback before warm-up.
  try {
    canvas.save();
    canvas.clipRect(panel);
    atlas.drawLevel(canvas, 2, destination); // Entire background destination.
    canvas.restore();
  } finally {
    atlas.dispose(); // The cache keeps its own handle.
  }
}
```

For one rectangle use `cache.update(current, damage: bounds)`. For many small edits use `updateRegions`. It tracks a box in each touched tile and checks every sliding 4×4 group of tiles. At tolerance 2, even hundreds of edits can qualify if no group contains more than 128 covered pixels. Repeated edits at one position count once. Skipped damage is retained until an actual refresh. Both calls return a full-coverage atlas. Inspect `lastUpdate` and `pendingBound` for the decision and ideal error allowance. A resize or omitted damage forces a rebuild. Call `reset()` on any break in the sequence.

The default tolerance is zero. A positive tolerance counts extra error in 0–255 premultiplied SDR channel units relative to a fresh dense box atlas before rounding. It is independent of the blur's approximation error. A physical Pixel showed up to four levels of difference in a patch test. `incremental: true` enables an experimental source-grid patch when a refresh is needed. It can cost more than rebuilding, especially on macOS. Avoid using this cache to discover changes by reading the screen back. The separate [native Metal experiment](https://github.com/Rahiche/hyperblur/tree/main/native/metal) requires a known integer scroll and is not dispatched from Dart.

## Panning a full-size background

Use `HyperBlurPanCache` for a compositor that **knows** the physical displacement of the source. A new pixel at (x, y) must equal the previous pixel at (x + dx, y + dy) wherever they overlap. For example, if the camera moves right one source pixel and the content moves left, pass `dx: 1`. Newly exposed pixels can contain anything. Render any fixed foreground text and glass separately. Keep the input full size.

```dart
// Warm up once before using the cache.
await HyperBlurShaders.warmUp();
final cache = HyperBlurPanCache(
  levels: 5,
  tolerance: 8,
  mode: HyperBlurPanMode.midpoint,
);

// Repeat for each full-size ui.Image. Steps are relative to the previous call.
void paintPan(ui.Canvas canvas, ui.Image frame, int dx, int dy) {
  final atlas = cache.update(frame, dx: dx, dy: dy);
  final bounds = ui.Rect.fromLTWH(
    0, 0, frame.width.toDouble(), frame.height.toDouble(),
  );
  if (atlas == null) {
    canvas.drawImage(frame, ui.Offset.zero, ui.Paint());
    return;
  }
  try {
    atlas.drawLevel(canvas, 2, bounds);
  } finally {
    atlas.dispose();
  }
}

// Call cache.reset() before unknown motion or any independent source edit.
// Call cache.dispose() when the sequence ends.
```

Import `dart:ui` as `ui`. The caller owns each input image. Use one cache per sequence. The first call, a resize or an excessive residual rebuilds the field. Call `reset()` for fixed overlays baked into the source, changed text, reflow, fractional motion, zoom, video or a skipped input with uncertain displacement. Gesture deltas alone do not establish image correspondence.

The default tolerance is zero. With hardware bilinear reduction the cache retains an exact alignment of 8×8 averages. At five levels the following options allow tradeoffs within a tolerance of eight additional ideal channel codes out of 255.

* `midpoint` uses the range of possible partial sums. It reduces the worst-case error on narrow strips compared with assuming uniform brightness.
* `linear` assumes a uniform cell. It did better on our smooth gradient.
* `snap` rounds to a grid alignment. It can hold still and then jump. It supports residual displacement in both axes. For the other modes an inexact displacement on both axes or an unsupported first pass triggers a fresh reduction.

Check `reusedRegion` and `lastBound` after a successful call. The bound applies after the fitted blur in ideal arithmetic relative to fresh dense reduction. GPU rounding, final blending and position changes of the foreground are separate. `reduceImage` exposes the guarded grid for custom comparisons. Its individual texels and a different downstream filter do not inherit that bound. Flutter frame rate did not consistently improve. [Compare devices and recordings](https://rahiche.github.io/hyperblur/benchmarks.html#transport).

## Animating a transition between two layers

Use `HyperBlurBlend` when a reveal or crossfade moves over two fixed, equal-size, opaque SDR images. Both layers stay at the full target resolution. The animation controls a grid of opacity vertices. Each vertex sits at a multiple of 32 physical pixels, including the first vertex at zero and the last at or past the far edge. Supply an opaque `ui.Image` of exactly `maskWidth` by `maskHeight`, with the blend amount in red. Black selects the first layer and white the second. The shader interpolates in encoded color space. Use a new mask each frame.

```dart
// Prepare before starting the animation. Keep this object across frames.
final transition = await HyperBlurBlend.prepare(city, mountains);

// Inside paint, using a physical-pixel canvas and full-size bounds.
transition.drawBackground(canvas, mask);
final atlas = transition.update(mask);
try {
  canvas.save();
  canvas.clipRRect(glass);
  atlas.drawLevel(canvas, 2, bounds);
  canvas.restore();
} finally {
  atlas.dispose();
}
```

Apply the same transform to the background and the glass. For a logical-pixel Flutter canvas, save, scale by the inverse device pixel ratio, draw in physical coordinates, then restore. Match `bounds` to the entire image with origin zero. Clip to the glass separately. Use multiple levels of the same atlas for different surfaces. The example assumes the mask is ready before painting. The [benchmark](../benchmarks/focus/blend.dart) creates it on the GPU.

Preparation retains clones of the two images. The caller still owns the originals and masks. Dispose the transition at the end of its lifetime. Replace it if either layer changes. The first GPU pass may be deferred. Allow time for setup and warm it before a latency-sensitive animation. The two full-size layers alone are about 63 MiB at 4K RGBA8. The persistent statistics add five RGB texels per guarded cell, about 174 KiB at 4K in RGBA8. A temporary horizontal pass adds about 3 MiB. Allocation strategy and texture compression vary by device.

The method is experimental. It relies on knowing the two layers and the spatial blend in advance of each draw. For arbitrary changing content, start with dense `HyperBlurAtlasPipeline.processImage`. For custom pipelines, `reduce(mask)` returns a caller-owned grid. `filterReduced` borrows such a grid and checks the guarded dimensions. Both the grid and the resulting atlas can be released independently. See the [live device comparison](https://rahiche.github.io/hyperblur/benchmarks.html#blend) for setup costs, timing limits and measured differences.

## Changing backgrounds

`HyperBlurStream` is experimental. Use it when the app already owns the full-size pixels. For a feed, render opaque, full-width items in order at native scale. Specify integer physical pixels. The first item may be cropped at the top and the final item at the bottom. Each item can have a different height. The blur must see the same pixels as the display.

```dart
await HyperBlurShaders.warmUp(strict: true);
final stream = await HyperBlurStream.create();
final bank = HyperBlurAtlasPipeline.continuous(
  levels: 5, dense: true, bilinearReduction: true,
);
```

With filtered sampler support, `stream` is non-null. For a retained feed, call `stream.profile(card)` once per new full-size image and retain this profile alongside that card. Replace the profile before drawing a changed card. Dispose the old profile on replacement or eviction. A profile stores roughly one RGBA value per 32 horizontal pixels per scanline plus four guard columns. The caller owns the original image.

```dart
HyperBlurAtlas? blurFeed(
  HyperBlurStream stream,
  HyperBlurAtlasPipeline bank,
  List<HyperBlurProfile> visible,
  int topCrop,
  int viewportHeight,
) {
  final grid = stream.stack(visible, skip: topCrop, height: viewportHeight);
  try {
    return bank.filterReduced(grid,
      sourceWidth: visible.first.width, sourceHeight: viewportHeight);
  } finally {
    grid.dispose();
  }
}
```

Draw the original cards directly at the same offsets. Draw the returned atlas through the glass shapes. Dispose the atlas after use. Keep the pipeline and stream for subsequent frames and dispose them when finished. The [feed app](../benchmarks/focus/feed.dart) creates and evicts cards during scrolling.

When items change frequently, pass the visible `List<ui.Image>` directly to `stream.strips(images, skip: topCrop, height: viewportHeight)` in place of `stack`. This route keeps no profile cache. It averages every input row. The optional `dense: false` selects a symmetric sparse pattern. To use that pattern on one new frame, call `stream.mirror(frame)`. Optional `x`, `y`, `width` and `height` specify a pixel crop. Supply the **crop** dimensions to `filterReduced`. Fine repeating details can flash with either sparse method. Prefer dense for text, barcode-like patterns and unknown content.

For a precomposited frame, translucent or overlapping cards, fractional scrolling, zooming, different item widths or a null stream, use `bank.processImage(fullFrame)` on the actual visible composite. If the atlas is unavailable, draw without the effect or use a platform blur. A Flutter video texture handle is distinct from a `ui.Image`. The [native decoder study](../benchmarks/ports/gles/README.md) uses a SurfaceTexture directly. It requires an Android renderer. Copying each frame to Dart would add work outside those timings.

## When the entire background changes every frame

[HyperBlurLive](../lib/src/hyperblur_live_widget.dart) gives one current background to every panel. It takes a drawing callback, or a synchronous source of existing Flutter images. It uses a full-resolution image for display and a five-level atlas for glass. The default samples every input pixel. Nothing from an earlier frame contributes to this blur.

For a custom feed, draw all currently visible items into the supplied canvas. Clip each item in its own save/restore pair. This avoids creating an intermediate image per item and copying those images into another full viewport. It helps most when the items are already being redrawn. Existing Flutter widget trees can keep using a scope. The callback draws canvas content and does not capture arbitrary widgets.

```dart
Widget liveFeed(Listenable ticks, void Function(Canvas, Size) drawFeed) {
  return HyperBlurLive(
    repaint: ticks,
    paintBackground: drawFeed,
    paintGlass: (canvas, size, atlas) {
      final viewport = Offset.zero & size;
      final panel = Rect.fromLTWH(20, 28, size.width - 40, 96);
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(panel, const Radius.circular(24)));
      atlas.drawLevel(canvas, 2, viewport);
      canvas.restore();
    },
  );
}
```

Use a bounded parent. The callbacks use logical coordinates. The widget records at the current device pixel ratio and draws the original image behind the glass. A repaint notification updates the canvas without a widget rebuild. The atlas belongs to the widget and is available only during the callback. For a caller-owned pipeline, pass `pipeline:` and dispose it on teardown.

For an existing full-size `ui.Image`, use `HyperBlurLive.image(source: () => latestImage, repaint: ticks, paintGlass: drawGlass)`. The caller keeps ownership of its image. Use a matching viewport aspect ratio. The package clones the handle, so no extra pixel copy or readback is needed at this boundary. A hardware video player exposing only a Flutter texture ID does not directly supply a `ui.Image`. Avoid per-frame CPU readback to bridge that gap.

For a custom render loop, call `HyperBlurShaders.warmUp()` before the first frame. Reuse one `HyperBlurAtlasPipeline.continuous(levels: 5, bilinearReduction: true)`. Each frame, create a `HyperBlurLiveFrame.record` in physical pixels or call `HyperBlurLiveFrame.fromImage`. Call `drawBackground`, draw from its atlas, and dispose the frame after recording. To try a single snapshot for both filter directions, call `pipeline.enableCombinedFilter()` after warm-up and before first use. A false result keeps separate snapshots. This is experimental. The measured benefit varied.

The optional [liquid glass example](../example/lib/live.dart) uses a reusable `HyperBlurDropPainter` and analytic pairs of drops. The painter takes shape coordinates in the supplied design size or destination-local units. Blur widths use source pixels. `bounded: false` disables the tight rectangles for comparison. On older Flutter versions without filtered shader samplers the factory returns null and the example draws a simple clipped panel.

From the repository root, run `./example/run_live.sh` with a configured Flutter device. The script generates a temporary Android and iOS runner and prints its path. Use `--prepare` to generate it without launching. The generated iOS project needs a local development team for a device build. Tap to pause and resume. The [mobile study](../benchmarks/focus/README.md#live-glass-on-changing-frames) measures the underlying drawing paths. A [separate test](../benchmarks/focus/README.md#public-widget-on-physical-phones) measures the public widget with a fully redrawn scrolling feed. The example animation has no timing claim.

## Hardware-decoded video

Use the experimental `HyperBlurVideoController` when the app can give HyperBlur the path to a local, unprotected, upright H.264 video. The plugin owns the decoder and the output texture. It does not import another player's texture ID. It plays silent backgrounds at a constant rate. Use even-sized 8-bit SDR clips, with square pixels and no rotation metadata. The measured fixture is 1920×1080, BT.709, 30 fps. Variable frame rate, rotation, audio sync, HDR, network streaming and DRM are outside the tested scope.

Android 10+ needs a hardware AVC decoder and OpenGL ES 3 with external texture sampling. iOS 17+ needs a hardware AVC decoder and Metal. Older systems keep the Dart image and canvas APIs. These minimums apply to this video feature. An unavailable hardware path reports an error. Rebuild the native app after adding the plugin.

```dart
// Open once. This example keeps the full-resolution image sharp outside
// one rounded rectangle. The widget fits the video into a bounded parent.
final video = await HyperBlurVideoController.openFile(
  absolutePath,
  mode: HyperBlurVideoMode.panel,
  panel: const Rect.fromLTRB(.08, .14, .72, .62),
  cornerRadius: 68,
  sigma: 48,
);

// Inside build, after opening the controller
Widget view = AspectRatio(
  aspectRatio: video.size.aspectRatio,
  child: HyperBlurVideo(controller: video),
);

// Start from a playback handler. The future runs until paused or stopped.
await video.play(loop: true, fps: 30);
```

Use `video.pause()` when the app goes inactive. Await the playback future before restarting, rewinding or stepping. Use `await video.nextFrame()` to advance manually. It returns the presentation timestamp or null at end of file. Remove the widget and call `await video.close()` when finished. Errors from opening and advancing should be handled by the app. The [runnable example](../example/lib/video.dart) shows the lifecycle and mode switches. From the repository root run `./example/run_video.sh -d DEVICE_ID`. The generated runner uses the test reel. Use `--prepare` to configure its local development team in Xcode before an iPhone build.

| Mode | What Flutter receives |
|---|---|
| `full` (default) | Full-size blur with native enlargement |
| `panel` | Full-size video with one blurred rectangle. Coordinates are fractions of the source from the top left. The panel is fixed for the lifetime of the controller. |
| `compact` | Fully blurred texture with 1/8 the width and height. Flutter performs the final enlargement. Use dimensions divisible by eight. |

Each density setting starts at the original input resolution. Sigma is approximate, from 16 to 96 source pixels. The default Android reduction averages every 2×2 neighborhood, then reduces the result to the blur grid. On iOS the shader reads the decoder's two native planes directly. No intermediate full-size RGB conversion image is allocated in these playback paths. The final Flutter texture and small working textures are still necessary. The plugin does not promise that drivers, decoders or Flutter internals make no copies.

Android also supports `androidReduction: HyperBlurAndroidReduction.singlePass` to gather every sample in one pass, or `stratified` to sample only a quarter of the pixels. The latter can flicker on repeating detail. Neither is a universal speed improvement. On iOS these settings leave the dense plane path unchanged. See the [physical device comparisons](https://rahiche.github.io/hyperblur/benchmarks.html#decoder).

### Flutter video_player integration

The optional [hyperblur_video_player package](../packages/hyperblur_video_player) provides a backend for standard `VideoPlayerController.file` and `VideoPlayer` use. Install once at startup, then select an exact file before initializing the controller. Other sources use their existing player. Selected files use one silent HyperBlur decoder and one Flutter texture. An already opened player has to be reopened. The adapter does not sample a foreign texture or copy a player frame through Dart.

Use `renderAhead: true` on `HyperBlurPlayback` or `HyperBlurVideoController.openFile` to prepare the next output in advance. This can shorten a later request. It retains a future output and can do unnecessary work if the viewer pauses or seeks. `androidReadAhead: true` prepares only the decoder frame. Rendering ahead takes precedence. Both settings default to false. The [playback measurements](https://rahiche.github.io/hyperblur/benchmarks.html#playback) separate preparation, request time and Flutter frame span.
