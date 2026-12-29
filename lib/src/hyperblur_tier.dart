import 'dart:math' as math;
import 'dart:ui' show Size;

/// Quality and performance tier for [HyperBlur], [HyperBlurGlass], and
/// [HyperBlurScope].
enum HyperBlurTier {
  /// Ultra-fast 4-tap Blue-Noise Rotated Centrosymmetric (`BN-RC4`) coarse
  /// lattice (or 5-pair separable bilinear in standalone mode).
  ///
  /// Best for large-radius UI backdrops, 120 Hz animations, and many stacked
  /// frosted glass panels.
  fast,

  /// Temporally stratified `T-BN-RC4` using golden-ratio phase offsets and
  /// 3×3 neighborhood variance-clamped EMA on the coarse grid.
  ///
  /// Eliminates shimmer during smooth camera pans and feed scrolling with zero
  /// ghosting.
  temporal,

  /// Balanced 8-tap dual-ring `BN-RC8` (or 8-pair separable bilinear in
  /// standalone mode).
  ///
  /// High single-frame fidelity over photos and rich gradients while staying
  /// well under a 120 Hz frame budget.
  balanced,

  /// High-fidelity 12-tap three-ring centrosymmetric pass (or 12-pair
  /// separable bilinear in standalone mode).
  ///
  /// Best for crisp 1px UI typography, wireframes, and high-contrast HDR edges.
  exact,
}

/// Exact coarse grid dimensions and physical UV registration scale.
class HyperBlurCoarseGrid {
  /// Creates a coarse grid descriptor for [width] × [height] at [scale].
  const HyperBlurCoarseGrid({
    required this.width,
    required this.height,
    required this.scale,
    required this.uvScaleX,
    required this.uvScaleY,
  });

  /// Coarse buffer width (`ceil(sourceWidth / scale)`).
  final int width;

  /// Coarse buffer height (`ceil(sourceHeight / scale)`).
  final int height;

  /// Power-of-two decimation factor (`1, 4, 8, 16, 32, 64, ...`).
  final int scale;

  /// Horizontal physical UV scale (`sourceWidth / (width * scale)`).
  ///
  /// Prevents non-divisible aspect stretch (e.g. `2160 / (68 * 32) = 0.99265`).
  final double uvScaleX;

  /// Vertical physical UV scale (`sourceHeight / (height * scale)`).
  final double uvScaleY;

  /// Coarse grid dimensions as a Flutter [Size].
  Size get size => Size(width.toDouble(), height.toDouble());

  /// Approximate RGBA8 GPU texture footprint in bytes (`width * height * 4`).
  int get memoryBytes => width * height * 4;
}

/// Analytical variance conservation, coarse grid sizing, and temporal lag math
/// for HyperBlur pipelines.
abstract final class HyperBlurMath {
  /// Golden-ratio conjugate (`φ⁻¹ ≈ 0.61803398875`) for 1D temporal rotation.
  static const double goldenRatioConjugate = 0.6180339887498949;

  /// Plastic-constant reciprocal (`ρ⁻¹ ≈ 0.75487766625`) for radial phase shift.
  static const double plasticReciprocal = 0.7548776662466927;

  /// Selects the optimal power-of-two decimation scale `S` for a Gaussian
  /// standard deviation [sigma] in physical pixels.
  ///
  /// Keeps `sigmaRes <= 1.90` across all `sigma` up to 512+ px so the
  /// separable 13-texel coarse residual preserves >99.7% of Gaussian tail
  /// energy without box truncation.
  static int scaleForSigma(double sigma) {
    if (sigma <= 3.5) return 1;
    if (sigma <= 8.5) return 4;
    if (sigma <= 17.0) return 8;
    if (sigma <= 34.0) return 16;
    if (sigma <= 68.0) return 32;
    if (sigma <= 136.0) return 64;
    final exp = (math.log(sigma / 2.125) / math.ln2).ceil();
    return 1 << math.max(7, exp);
  }

  /// Computes the variance-conserving coarse residual standard deviation
  /// `sigmaRes` in coarse texels:
  ///
  /// `sigmaRes = sqrt(max(0, sigma^2 / S^2 - 5/12 + 1/(12*S^2)))`
  ///
  /// This accounts for both the downsampling box variance `(S^2 - 1)/12` and
  /// the 4-tap Cubic B-Spline reconstruction variance `S^2 / 3`.
  static double residualSigma(double sigma, [int? scale]) {
    final s = scale ?? scaleForSigma(sigma);
    if (s <= 1) return math.max(0.0, sigma);
    final sf = s.toDouble();
    final variance =
        (sigma * sigma) / (sf * sf) - (5.0 / 12.0) + (1.0 / (12.0 * sf * sf));
    return variance <= 0.0 ? 0.0 : math.sqrt(variance);
  }

  /// Computes exact `ceil(W/S) × ceil(H/S)` coarse grid dimensions and
  /// physical UV registration scale to avoid non-divisible edge stretching.
  static HyperBlurCoarseGrid coarseGrid(Size sourceSize, double sigma) {
    final s = scaleForSigma(sigma);
    final srcW = math.max(1.0, sourceSize.width);
    final srcH = math.max(1.0, sourceSize.height);
    final coarseW = math.max(1, (srcW / s).ceil());
    final coarseH = math.max(1, (srcH / s).ceil());
    return HyperBlurCoarseGrid(
      width: coarseW,
      height: coarseH,
      scale: s,
      uvScaleX: srcW / (coarseW * s),
      uvScaleY: srcH / (coarseH * s),
    );
  }

  /// Computes the dimensionless blur-normalized temporal Péclet number:
  ///
  /// `Pe_t = (velocityPxPerFrame / sigma) * ((1 - alpha) / alpha)`
  ///
  /// Values `<= 0.15` are variance-dominated (temporal stratification wins);
  /// values `> 0.15` without motion vectors should favor static `BN-RC` or
  /// motion-compensated history reprojection.
  static double temporalPeclet({
    required double velocityPxPerFrame,
    required double sigma,
    double alpha = 0.22,
  }) {
    if (sigma <= 0.0 || alpha <= 0.0 || alpha >= 1.0) return 0.0;
    return (velocityPxPerFrame.abs() / sigma) * ((1.0 - alpha) / alpha);
  }

  /// Recommends a [HyperBlurTier] based on workload characteristics.
  static HyperBlurTier recommendTier({
    required double sigma,
    bool hasCrispTextOrWireframes = false,
    bool isHdr = false,
    double velocityPxPerFrame = 0.0,
  }) {
    if (sigma <= 12.0 || hasCrispTextOrWireframes || isHdr) {
      return HyperBlurTier.exact;
    }
    final pe = temporalPeclet(
      velocityPxPerFrame: velocityPxPerFrame,
      sigma: sigma,
    );
    if (pe > 0.15) return HyperBlurTier.fast;
    return velocityPxPerFrame > 0.0
        ? HyperBlurTier.temporal
        : HyperBlurTier.balanced;
  }

  /// Golden-ratio toroidal phase offset for frame index [frameIndex].
  static double temporalPhase(int frameIndex) {
    final v = frameIndex * goldenRatioConjugate;
    return v - v.floorToDouble();
  }
}
