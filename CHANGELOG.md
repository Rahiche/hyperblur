## 0.1.0

* Initial release of `hyperblur`.
* Added `HyperBlur` backdrop blur widget and `HyperBlurGlass` frosted glass card powered by Impeller/Skia fragment shaders (`BN-RC4`, `BN-RC8`, `T-BN-RC4`, and 4-tap Cubic B-Spline reconstruction).
* Added `HyperBlurImage` for zero-copy 4-tap Cubic B-Spline reconstruction from pre-downsampled coarse backdrops.
* Added `HyperBlurMath` analytical variance budgeting, `ceil(H/S)` exact-UV registration helpers, temporal Péclet lag estimation, and tier recommendation utilities.
* Automatic fallback to Flutter's built-in `ImageFilter.blur` when shader image filters are unavailable.
