import 'dart:ui' as ui;

import 'hyperblur_shaders.dart';
import 'hyperblur_tier.dart';

/// Immutable snapshot of a filtered coarse GPU texture produced by
/// [HyperBlurPipeline].
class HyperBlurCoarseField {
  /// Creates a coarse field descriptor around [image].
  const HyperBlurCoarseField({
    required this.image,
    required this.grid,
    required this.sourceSize,
    required this.sigma,
    required this.linearLight,
  });

  /// Tiny GPU-resident coarse blurred texture (`ceil(W/S) × ceil(H/S)`).
  final ui.Image image;

  /// Exact coarse grid dimensions and physical UV scale.
  final HyperBlurCoarseGrid grid;

  /// Original physical source dimensions before decimation.
  final ui.Size sourceSize;

  /// Effective Gaussian standard deviation in physical pixels.
  final double sigma;

  /// Whether [image] stores gamma-2.0 linear-light RGB values that should be
  /// decoded via `sqrt()` during Cubic B-Spline reconstruction.
  final bool linearLight;

  /// Releases the underlying GPU texture handle.
  void dispose() {
    image.dispose();
  }
}

/// Reusable, zero-allocation GPU coarse-lattice blur pipeline.
///
/// Caches all [ui.FragmentShader] instances across frames and manages optional
/// temporal history (`T-BN-RC`) for shimmer-free scrolling and animated scenes.
class HyperBlurPipeline {
  ui.FragmentShader? _downsampleShader;
  ui.FragmentShader? _residualShaderH;
  ui.FragmentShader? _residualShaderV;
  ui.FragmentShader? _temporalShader;
  ui.Image? _historyImage;
  int _historyW = 0;
  int _historyH = 0;
  int _frameIndex = 0;
  bool _disposed = false;

  /// Ensures shader handles are initialized from [HyperBlurShaders].
  bool ensureShadersReady() {
    if (_disposed) return false;
    _downsampleShader ??= HyperBlurShaders.downsampleProgram?.fragmentShader();
    _residualShaderH ??= HyperBlurShaders.residualProgram?.fragmentShader();
    _residualShaderV ??= HyperBlurShaders.residualProgram?.fragmentShader();
    _temporalShader ??= HyperBlurShaders.temporalProgram?.fragmentShader();
    return _residualShaderH != null && _residualShaderV != null;
  }

  /// Clears temporal EMA history (call on scene cuts or large layout jumps).
  void resetHistory() {
    _historyImage?.dispose();
    _historyImage = null;
    _historyW = 0;
    _historyH = 0;
  }

  /// Runs the complete on-GPU coarse-lattice pipeline directly on [sourceImage]:
  ///   1. Direct `BN-RC` coarse downsample (`sourceImage -> ceil(W/S) × ceil(H/S)`)
  ///   2. Variance-conserving separable H+V residual Gaussian on the tiny coarse grid
  ///   3. Optional 3×3 variance-clamped temporal EMA (`T-BN-RC`)
  ///
  /// The caller owns the returned [HyperBlurCoarseField] and must call
  /// [HyperBlurCoarseField.dispose] once it is replaced or no longer needed.
  HyperBlurCoarseField? processImage(
    ui.Image sourceImage, {
    required double sigma,
    HyperBlurTier tier = HyperBlurTier.balanced,
    bool linearLight = true,
    ui.Offset shiftPixels = ui.Offset.zero,
    double temporalAlpha = 0.22,
    double temporalClampGamma = 1.25,
  }) {
    if (_disposed || !ensureShadersReady() || _downsampleShader == null) {
      return null;
    }

    final srcSize = ui.Size(
      sourceImage.width.toDouble(),
      sourceImage.height.toDouble(),
    );
    final safeSigma = sigma.clamp(0.5, 512.0);
    final grid = HyperBlurMath.coarseGrid(srcSize, safeSigma);

    final tierValue = switch (tier) {
      HyperBlurTier.fast => 1.0,
      HyperBlurTier.temporal => 1.0,
      HyperBlurTier.balanced => 2.0,
      HyperBlurTier.exact => 3.0,
    };
    final phase = tier == HyperBlurTier.temporal
        ? HyperBlurMath.temporalPhase(_frameIndex++)
        : 0.0;

    // Pass 1: Direct coarse BN-RC downsample on GPU
    final ds = _downsampleShader!;
    ds.setFloat(0, grid.width.toDouble());
    ds.setFloat(1, grid.height.toDouble());
    ds.setFloat(2, srcSize.width);
    ds.setFloat(3, srcSize.height);
    ds.setFloat(4, grid.scale.toDouble());
    ds.setFloat(5, tierValue);
    ds.setFloat(6, phase);
    ds.setFloat(7, linearLight ? 1.0 : 0.0);
    ds.setImageSampler(0, sourceImage);

    final rawCoarse = _renderShaderSync(ds, grid.width, grid.height);
    final filtered = _runResidualAndTemporal(
      rawCoarse,
      grid: grid,
      sigma: safeSigma,
      useTemporal: tier == HyperBlurTier.temporal,
      shiftPixels: shiftPixels,
      temporalAlpha: temporalAlpha,
      temporalClampGamma: temporalClampGamma,
    );
    rawCoarse.dispose();

    return HyperBlurCoarseField(
      image: filtered,
      grid: grid,
      sourceSize: srcSize,
      sigma: safeSigma,
      linearLight: linearLight,
    );
  }

  /// Applies the variance-conserving separable residual Gaussian (and optional
  /// temporal EMA) to an already-decimated coarse texture captured directly
  /// from a `RenderRepaintBoundary.toImageSync(pixelRatio: dpr / scale)`.
  ///
  /// Note: `rawCoarse` is NOT disposed by this method; the caller retains
  /// ownership of `rawCoarse`.
  HyperBlurCoarseField? processCoarseCapture(
    ui.Image rawCoarse, {
    required ui.Size physicalSourceSize,
    required double sigma,
    required HyperBlurCoarseGrid grid,
    bool useTemporal = false,
    ui.Offset shiftPixels = ui.Offset.zero,
    double temporalAlpha = 0.24,
    double temporalClampGamma = 1.25,
  }) {
    if (_disposed || !ensureShadersReady()) return null;

    final filtered = _runResidualAndTemporal(
      rawCoarse,
      grid: grid,
      sigma: sigma.clamp(0.5, 512.0),
      useTemporal: useTemporal,
      shiftPixels: shiftPixels,
      temporalAlpha: temporalAlpha,
      temporalClampGamma: temporalClampGamma,
    );

    return HyperBlurCoarseField(
      image: filtered,
      grid: grid,
      sourceSize: physicalSourceSize,
      sigma: sigma,
      linearLight: false, // RepaintBoundary capture is already sRGB premultiplied
    );
  }

  ui.Image _runResidualAndTemporal(
    ui.Image inputCoarse, {
    required HyperBlurCoarseGrid grid,
    required double sigma,
    required bool useTemporal,
    required ui.Offset shiftPixels,
    required double temporalAlpha,
    required double temporalClampGamma,
  }) {
    final cw = inputCoarse.width;
    final ch = inputCoarse.height;
    final sigmaRes = HyperBlurMath.residualSigma(sigma, grid.scale);

    ui.Image current;
    if (sigmaRes > 0.08) {
      // Pass 2a: Horizontal 1D bilinear residual
      final sh = _residualShaderH!;
      sh.setFloat(0, cw.toDouble());
      sh.setFloat(1, ch.toDouble());
      sh.setFloat(2, sigmaRes);
      sh.setFloat(3, 1.0);
      sh.setFloat(4, 0.0);
      sh.setFloat(5, 0.0);
      sh.setImageSampler(0, inputCoarse);
      final horiz = _renderShaderSync(sh, cw, ch);

      // Pass 2b: Vertical 1D bilinear residual
      final sv = _residualShaderV!;
      sv.setFloat(0, cw.toDouble());
      sv.setFloat(1, ch.toDouble());
      sv.setFloat(2, sigmaRes);
      sv.setFloat(3, 0.0);
      sv.setFloat(4, 1.0);
      sv.setFloat(5, 0.0);
      sv.setImageSampler(0, horiz);
      current = _renderShaderSync(sv, cw, ch);
      horiz.dispose();
    } else {
      // Clone handle cheaply when sigmaRes is negligible
      current = inputCoarse.clone();
    }

    if (useTemporal && _temporalShader != null) {
      final hist = _historyImage;
      if (hist != null && _historyW == cw && _historyH == ch) {
        final ts = _temporalShader!;
        ts.setFloat(0, cw.toDouble());
        ts.setFloat(1, ch.toDouble());
        ts.setFloat(2, temporalAlpha.clamp(0.05, 1.0));
        ts.setFloat(3, temporalClampGamma.clamp(0.5, 4.0));
        ts.setFloat(4, shiftPixels.dx / grid.scale);
        ts.setFloat(5, shiftPixels.dy / grid.scale);
        ts.setImageSampler(0, current);
        ts.setImageSampler(1, hist);

        final stabilized = _renderShaderSync(ts, cw, ch);
        current.dispose();
        hist.dispose();
        _historyImage = stabilized.clone();
        return stabilized;
      } else {
        hist?.dispose();
        _historyImage = current.clone();
        _historyW = cw;
        _historyH = ch;
      }
    }

    return current;
  }

  static ui.Image _renderShaderSync(ui.FragmentShader shader, int w, int h) {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final paint = ui.Paint()..shader = shader;
    canvas.drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), paint);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(w, h);
    picture.dispose();
    return image;
  }

  /// Releases all cached shader and history GPU resources.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    resetHistory();
    _downsampleShader?.dispose();
    _residualShaderH?.dispose();
    _residualShaderV?.dispose();
    _temporalShader?.dispose();
    _downsampleShader = null;
    _residualShaderH = null;
    _residualShaderV = null;
    _temporalShader = null;
  }
}
