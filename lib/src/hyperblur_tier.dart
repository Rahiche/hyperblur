import 'dart:math' as math;
import 'dart:ui' show Size;

/// Quality and performance tier for [HyperBlur], [HyperBlurGlass], and
/// [HyperBlurScope].
enum HyperBlurTier {
  /// Direct coarse capture in a scope. One sample per row and column
  /// for larger blocks of an explicit image. Use for low-detail content.
  fast,

  /// Balanced sampling with optional motion-compensated history blending.
  temporal,

  /// Oversampled scope capture. Uses complementary footprints on full
  /// images at scale 32 and two permutations on smaller sparse tiles.
  balanced,

  /// Full-resolution input followed by dense block reduction. The legacy
  /// name describes coverage. The final blur still approximates a Gaussian.
  exact,
}

/// Placement of 16 sparse footprints in a 32-pixel tile. Applies only to
/// balanced and temporal tiers when reducing full-resolution images at scale 32.
enum HyperBlurSampling {
  /// Original complementary layout.
  complementary,

  /// Alternative row and tile maps selected using filtered alias energy.
  /// Retains cubic moments and the 4×4 partition. See RESULTS.md for limits.
  spectral,
}

/// How to display a filtered field at scale 32. Other scales use [cubic].
enum HyperBlurReconstruction {
  /// Evaluate a cubic B-spline at each output pixel.
  cubic,

  /// Cache a centered 4× finer cubic field and use bilinear interpolation.
  cached,

  /// Use a 2× finer grid with corrected knots at cell centers and edges.
  /// Preserves 16×16 block means on the aligned grid before rounding.
  fitted,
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

  /// Selects the grid scale for a target standard deviation in physical
  /// pixels. The residual shader supports sigma up to 3.5 on the fine grid.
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

  /// Estimates the coarse residual standard deviation
  /// `sigmaRes` in coarse texels:
  ///
  /// `sigmaRes = sqrt(max(0, sigma^2 / S^2 - 5/12 + 1/(12*S^2)))`
  ///
  /// This accounts for both the downsampling box variance `(S^2 - 1)/12` and
  /// the cubic B-Spline reconstruction variance `S^2 / 3`.
  static double residualSigma(double sigma, [int? scale]) {
    final s = scale ?? scaleForSigma(sigma);
    if (s <= 1) return math.sqrt(math.max(0.0, sigma * sigma - 1 / 3));
    final sf = s.toDouble();
    final variance =
        (sigma * sigma) / (sf * sf) - (5.0 / 12.0) + (1.0 / (12.0 * sf * sf));
    return variance <= 0.0 ? 0.0 : math.sqrt(variance);
  }

  /// One-sided, normalized residual taps, including the center. At scale 32
  /// the complementary sampler can suppress all nonconstant 4-periodic modes
  /// with equal sums per offset mod 4. See RESULTS.md for the projection.
  static List<double> residualWeights(
    double sigmaRes, {
    bool matchPhases = false,
  }) {
    if (!sigmaRes.isFinite || sigmaRes < 0 || sigmaRes > 3.5) {
      throw RangeError.value(sigmaRes, 'sigmaRes');
    }
    if (sigmaRes == 0) return const [1];
    final radius = (3 * sigmaRes).ceil();
    final variance = sigmaRes * sigmaRes;
    final w = List.generate(
      radius + 1,
      (i) => math.exp(-0.5 * i * i / variance),
    );
    final total = 1 + 2 * w.skip(1).fold(0.0, (a, b) => a + b);
    final normal = [for (final v in w) v / total];
    if (!matchPhases || sigmaRes < 1.6 || sigmaRes > 2.05) return normal;
    final mass = List.filled(4, 0.0);
    final moment = List.filled(4, 0.0);
    for (int i = -radius; i <= radius; i++) {
      mass[i % 4] += normal[i.abs()];
      moment[i % 4] += i * i * normal[i.abs()];
    }
    final q = <double>[], delta = <double>[];
    double second = 0, spread = 0;
    for (int i = 0; i <= radius; i++) {
      final r = i % 4;
      q.add(normal[i] / (4 * mass[r]));
      delta.add(i * i - moment[r] / mass[r]);
      final both = (i == 0 ? 1 : 2) * q[i];
      second += both * i * i;
      spread += both * delta[i] * delta[i];
    }
    final slope = (variance - second) / spread;
    final taps = [
      for (int i = 0; i <= radius; i++) q[i] * (1 + slope * delta[i]),
    ];
    return taps.every((t) => t.isFinite && t >= 0) ? taps : normal;
  }

  /// Physical pixels per captured pixel before a scope builds its field.
  static int captureScale(HyperBlurTier tier, int scale) => switch (tier) {
    HyperBlurTier.fast => scale,
    HyperBlurTier.exact => 1,
    HyperBlurTier.balanced || HyperBlurTier.temporal => math.max(1, scale ~/ 4),
  };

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
  /// The tier helper uses 0.15 as a tunable rule of thumb for motion.
  /// Validate this choice on your content.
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
    return velocityPxPerFrame.abs() > 0.0
        ? HyperBlurTier.temporal
        : HyperBlurTier.balanced;
  }

  /// Golden-ratio toroidal phase offset for frame index [frameIndex].
  static double temporalPhase(int frameIndex) {
    final v = frameIndex * goldenRatioConjugate;
    return v - v.floorToDouble();
  }
}
