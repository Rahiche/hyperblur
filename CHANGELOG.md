## 0.2.0

* **Zero-Copy Shared Coarse Lattice (`HyperBlurScope` + `HyperBlurCard` + `HyperBlurPipeline`):** Captures and filters a live background once into a tiny L1/L2-resident coarse texture (`3.9–31 KB`, up to **11,800× less GPU backdrop memory** than per-card `BackdropFilter`) and shares it across any number of glass cards via a zero-rebuild `ValueNotifier`.
* **Eliminated Artificial Blur Noise:**
  * Replaced stochastic single-pass diagonal IGN grain in standalone `HyperBlur` / `HyperBlurGlass` with automatic `HyperBlurScope` upgrade, exact deterministic `5×5` Gaussian for small radii (`σ ≤ 6`), and clean hardware `ImageFilter.blur` fallback outside `HyperBlurScope`.
  * Upgraded `hyperblur_downsample.frag` (`balanced` / `exact`) to deterministic `4×4` (16-tap) and `5×5` (25-tap) Gaussian-weighted stratified block decimation — zero stochastic grain and zero temporal boiling.
  * Reduced optional reconstruction debanding dither to subtle `±0.35/255` and disabled it by default.
* **Flutter Impeller Nearest-Neighbor Sampler Fix:** Upgraded `hyperblur_reconstruct.frag` to an exact discrete 4×4 L1-cached Cubic B-Spline and `hyperblur_residual.frag` to an exact discrete ±6 (13-texel) separable Gaussian, eliminating blocky square artifacts on Impeller Metal/Vulkan.
* **Linear-Light Highlight Preservation:** Added gamma-2.0 linear-light downsampling and decoding (`+4% to +10%` highlight energy retention vs sRGB blur) and fixed premultiplied-alpha tint/specular blending.
* **Variance-Clamped Temporal EMA (`HyperBlurTier.temporal`):** Replaced the v0.1.0 120Hz `Ticker` `setState` shimmer loop with a real 3×3 neighborhood-clamped `hyperblur_temporal.frag` shader.
* **Fixed Scale Support & Handle Reuse:** Extended `HyperBlurMath.scaleForSigma` so `σ_res ≤ 2.0` up to `σ = 512 px`, and eliminated per-frame `FragmentShader.dispose()` churn in `HyperBlurImage`.

## 0.1.0

* Initial release of `hyperblur`.
* Added `HyperBlur` backdrop blur widget and `HyperBlurGlass` frosted glass card powered by Impeller/Skia fragment shaders (`BN-RC4`, `BN-RC8`, `T-BN-RC4`, and 4-tap Cubic B-Spline reconstruction).
* Added `HyperBlurImage` for zero-copy 4-tap Cubic B-Spline reconstruction from pre-downsampled coarse backdrops.
* Added `HyperBlurMath` analytical variance budgeting, `ceil(H/S)` exact-UV registration helpers, temporal Péclet lag estimation, and tier recommendation utilities.
* Automatic fallback to Flutter's built-in `ImageFilter.blur` when shader image filters are unavailable.
