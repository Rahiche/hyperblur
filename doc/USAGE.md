# Usage & API Guide

## Pre-Warming Shaders

Call `HyperBlurShaders.warmUp()` once during startup so the very first frame renders without shader compilation hitching:

```dart
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await HyperBlurShaders.warmUp();
  runApp(const MyApp());
}
```

## Choosing a Quality Tier

| Tier | Best For | Behavior |
|---|---|---|
| `HyperBlurTier.fast` | Large UI backdrops, fast animations | Single-ring 4-tap `BN-RC4` centrosymmetric pass |
| `HyperBlurTier.temporal` | Smooth panning, scrolling photos & video | Golden-ratio / plastic-constant phase-shifted `T-BN-RC4` |
| `HyperBlurTier.balanced` | Frosted cards, overlays, general UI *(default)* | Dual-ring 8-tap `BN-RC8` with antipodal symmetry |
| `HyperBlurTier.exact` | Crisp 1px text, wireframes, high-contrast HDR edges | Three-ring 12-tap Gaussian pass |

You can also pick a tier dynamically using `HyperBlurMath.recommendTier(...)`:

```dart
final tier = HyperBlurMath.recommendTier(
  sigma: 48,
  velocityPxPerFrame: 2.0,
  hasCrispTextOrWireframes: false,
);
```

## Zero-Copy Coarse Backdrop Reconstruction (`HyperBlurImage`)

When rendering many translucent cards over a shared backdrop (e.g., a dashboard or dock), reconstruct the full-resolution blurred surface directly from a single tiny coarse `ui.Image` using 4-tap hardware Cubic B-Spline interpolation and exact `ceil(H/S)` UV registration:

```dart
final grid = HyperBlurMath.coarseGrid(const Size(3840, 2160), 64.0);
// grid.width == 120, grid.height == 68, grid.uvScaleY == 2160 / (68 * 32)

HyperBlurImage(
  coarseImage: myCoarseBlurredImage,
  uvScale: Offset(grid.uvScaleX, grid.uvScaleY),
  tintColor: const Color(0xFFEAF4FF),
  tintStrength: 0.14,
  specularStrength: 0.75,
  child: cardContent,
);
```

## Analytical Variance & Scale Helpers

`HyperBlurMath` exposes the exact variance-conserving math used by our native Metal, CUDA, and OpenGL ES engines:

```dart
final scale = HyperBlurMath.scaleForSigma(64.0);         // 32
final sigmaRes = HyperBlurMath.residualSigma(64.0, 32);  // 1.893 coarse texels
final pe = HyperBlurMath.temporalPeclet(
  velocityPxPerFrame: 1.5,
  sigma: 64.0,
); // 0.083 (variance-dominated)
```

## Platform Notes

* Uses Flutter's `ImageFilter.shader` on Impeller and Skia for single-pass GPU execution.
* Automatically falls back to Flutter's built-in `ImageFilter.blur` if shaders are still loading or on renderers where `ImageFilter.isShaderFilterSupported` is `false`.
* Native Metal 4, CUDA, Android OpenGL ES 3.1/3.2, and iOS Metal reference implementations are included in `benchmarks/`.
