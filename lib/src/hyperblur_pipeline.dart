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
    this.guard = 0,
    this.reconstruction = HyperBlurReconstruction.cubic,
  });

  /// Extra coarse cells per side in [image]. The grid describes the interior.
  final int guard;

  /// Actual display mode after checking grid scale.
  final HyperBlurReconstruction reconstruction;

  /// Samples per coarse cell along each axis, including guard cells.
  int get subdivisions => switch (reconstruction) {
    HyperBlurReconstruction.cubic => 1,
    HyperBlurReconstruction.cached => 4,
    HyperBlurReconstruction.fitted => 2,
  };

  /// Origin in stored texel units. The fitted grid includes both endpoints.
  double get textureOrigin =>
      guard * subdivisions +
      (reconstruction == HyperBlurReconstruction.fitted ? 0.5 : 0.0);

  /// Texture with guard cells and any additional endpoint knots.
  final ui.Image image;

  /// Exact coarse grid dimensions and physical UV scale.
  final HyperBlurCoarseGrid grid;

  /// Original physical source dimensions before decimation.
  final ui.Size sourceSize;

  /// Effective Gaussian standard deviation in physical pixels.
  final double sigma;

  /// Whether the stored RGB channels need sRGB encoding during reconstruction.
  final bool linearLight;

  /// Releases the underlying GPU texture handle.
  void dispose() {
    image.dispose();
  }
}

/// Caches shader handles and optional history. Each pass creates an image.
/// Use one pipeline per source and call [resetHistory] on scene cuts.
class HyperBlurPipeline {
  final _reducers = <ui.FragmentShader>[];
  ui.FragmentShader? _residualShaderH;
  ui.FragmentShader? _residualShaderV;
  ui.FragmentShader? _temporalShader;
  ui.FragmentShader? _cacheShader;
  ui.Image? _historyImage;
  int _historyW = 0;
  int _historyH = 0;
  (ui.Size, int, double, bool, int, int, HyperBlurSampling)? _historyKey;
  bool _disposed = false;

  /// Ensures shader handles are initialized from [HyperBlurShaders].
  bool ensureShadersReady() {
    if (_disposed) return false;
    _residualShaderH ??= HyperBlurShaders.residualProgram?.fragmentShader();
    _residualShaderV ??= HyperBlurShaders.residualProgram?.fragmentShader();
    _temporalShader ??= HyperBlurShaders.temporalProgram?.fragmentShader();
    return _residualShaderH != null && _residualShaderV != null;
  }

  /// Clears temporal EMA history (call on scene cuts or large layout jumps).
  void resetHistory() {
    _historyImage?.dispose();
    _historyImage = null;
    _historyKey = null;
    _historyW = 0;
    _historyH = 0;
  }

  /// Reduces an existing image, filters it, then optionally blends history.
  /// Dispose the returned field when finished. The caller owns the input.
  /// [preserveEdges] includes two extra clamped cells per side at scale 32.
  /// Multiply each coarse sampling coordinate by [HyperBlurCoarseField.subdivisions]
  /// and add [HyperBlurCoarseField.textureOrigin], or use HyperBlurImage.fromField.
  HyperBlurCoarseField? processImage(
    ui.Image sourceImage, {
    required double sigma,
    HyperBlurTier tier = HyperBlurTier.balanced,
    bool linearLight = true,
    bool preserveEdges = false,
    HyperBlurSampling sampling = HyperBlurSampling.complementary,
    HyperBlurReconstruction reconstruction = HyperBlurReconstruction.cubic,
    ui.Offset shiftPixels = ui.Offset.zero,
    double temporalAlpha = 0.22,
    double temporalClampGamma = 1.25,
  }) {
    final size = ui.Size(
      sourceImage.width.toDouble(),
      sourceImage.height.toDouble(),
    );
    final target = sigma.clamp(0.5, 512.0);
    final grid = HyperBlurMath.coarseGrid(size, target);
    return _process(
      sourceImage,
      size,
      grid,
      target,
      captureScale: 1,
      sampling: sampling,
      reconstruction: reconstruction,
      guard: preserveEdges && grid.scale == 32 ? 2 : 0,
      linearLight: linearLight,
      permutations: switch (tier) {
        HyperBlurTier.fast => 1,
        HyperBlurTier.exact => 0,
        _ => 2,
      },
      useTemporal: tier == HyperBlurTier.temporal,
      shiftPixels: shiftPixels,
      temporalAlpha: temporalAlpha,
      temporalClampGamma: temporalClampGamma,
    );
  }

  /// Filters a scope capture. By default it is already at the final grid size.
  /// Pass a smaller [captureScale] for oversampled or full-coverage captures.
  /// The caller retains ownership of [rawCoarse].
  HyperBlurCoarseField? processCoarseCapture(
    ui.Image rawCoarse, {
    required ui.Size physicalSourceSize,
    required double sigma,
    required HyperBlurCoarseGrid grid,
    int? captureScale,
    HyperBlurReconstruction reconstruction = HyperBlurReconstruction.cubic,
    bool useTemporal = false,
    ui.Offset shiftPixels = ui.Offset.zero,
    double temporalAlpha = 0.22,
    double temporalClampGamma = 1.25,
  }) => _process(
    rawCoarse,
    physicalSourceSize,
    grid,
    sigma.clamp(0.5, 512.0),
    captureScale: captureScale ?? grid.scale,
    reconstruction: reconstruction,
    linearLight: false,
    permutations: 0,
    useTemporal: useTemporal,
    shiftPixels: shiftPixels,
    temporalAlpha: temporalAlpha,
    temporalClampGamma: temporalClampGamma,
  );

  HyperBlurCoarseField? _process(
    ui.Image input,
    ui.Size size,
    HyperBlurCoarseGrid grid,
    double sigma, {
    required int captureScale,
    int guard = 0,
    HyperBlurSampling sampling = HyperBlurSampling.complementary,
    required HyperBlurReconstruction reconstruction,
    required bool linearLight,
    required int permutations,
    required bool useTemporal,
    required ui.Offset shiftPixels,
    required double temporalAlpha,
    required double temporalClampGamma,
  }) {
    if (!ensureShadersReady()) return null;
    if (reconstruction != HyperBlurReconstruction.cubic &&
        grid.scale == 32 &&
        HyperBlurShaders.reconstructProgram == null) {
      return null;
    }
    if (captureScale < 1 ||
        grid.scale % captureScale != 0 ||
        (grid.scale & (grid.scale - 1)) != 0 ||
        input.width != (size.width / captureScale).ceil() ||
        input.height != (size.height / captureScale).ceil()) {
      throw ArgumentError(
        'Capture dimensions must match the physical size and power-of-two scale',
      );
    }
    final key = (
      size,
      grid.scale,
      sigma,
      linearLight,
      captureScale,
      guard,
      sampling,
    );
    if (!useTemporal || _historyKey != key) resetHistory();
    if (useTemporal) _historyKey = key;

    var remaining = grid.scale ~/ captureScale;
    // Raster captures can leave the final fractional texel transparent.
    // Extend the last fully covered texel instead of blurring in that padding.
    final clipX =
        captureScale > 1 &&
        input.width > 1 &&
        size.width / captureScale < input.width;
    final clipY =
        captureScale > 1 &&
        input.height > 1 &&
        size.height / captureScale < input.height;
    var pass = 0;
    var current = input;
    try {
      while (remaining > 1 || (pass == 0 && (linearLight || clipX || clipY))) {
        final program = HyperBlurShaders.downsampleProgram;
        if (program == null) return null;
        if (_reducers.length <= pass) _reducers.add(program.fragmentShader());
        final shader = _reducers[pass];
        final sparse = remaining > 4 && remaining <= 32 && permutations > 0;
        final step = sparse ? remaining : remaining.clamp(1, 4);
        final pad = pass == 0 ? guard * (remaining ~/ step) : 0;
        shader
          ..setFloat(0, current.width.toDouble())
          ..setFloat(1, current.height.toDouble())
          ..setFloat(2, step.toDouble())
          ..setFloat(3, sparse ? permutations.toDouble() : 0)
          ..setFloat(4, pass == 0 && linearLight ? 1 : 0)
          ..setFloat(
            5,
            pass == 0 ? (clipX ? 1.0 : 0.0) + (clipY ? 2.0 : 0.0) : 0.0,
          )
          ..setFloat(6, pad.toDouble())
          ..setFloat(
            7,
            sampling == HyperBlurSampling.spectral && grid.scale == 32 ? 1 : 0,
          )
          ..setFloat(8, 0)
          ..setFloat(9, 0)
          ..setImageSampler(0, current);
        final next = _renderShaderSync(
          shader,
          (current.width + step - 1) ~/ step + 2 * pad,
          (current.height + step - 1) ~/ step + 2 * pad,
        );
        if (!identical(current, input)) current.dispose();
        current = next;
        remaining ~/= step;
        pass++;
      }
      if (current.width != grid.width + 2 * guard ||
          current.height != grid.height + 2 * guard) {
        throw ArgumentError(
          'Filtered image size does not match the supplied grid',
        );
      }
      final filtered = _runResidualAndTemporal(
        current,
        grid: grid,
        matchPhases: permutations == 2 && grid.scale == 32,
        sigma: sigma,
        useTemporal: useTemporal,
        shiftPixels: shiftPixels,
        temporalAlpha: temporalAlpha,
        temporalClampGamma: temporalClampGamma,
      );
      final mode = grid.scale == 32
          ? reconstruction
          : HyperBlurReconstruction.cubic;
      return HyperBlurCoarseField(
        image: mode == HyperBlurReconstruction.cubic
            ? filtered
            : _cacheCubic(filtered, mode),
        reconstruction: mode,
        guard: guard,
        grid: grid,
        sourceSize: size,
        sigma: sigma,
        linearLight: linearLight,
      );
    } finally {
      if (!identical(current, input)) current.dispose();
    }
  }

  // Cache after temporal blending. History stays on the original grid.
  ui.Image _cacheCubic(ui.Image field, HyperBlurReconstruction mode) {
    try {
      final shader = _cacheShader ??= HyperBlurShaders.reconstructProgram!
          .fragmentShader();
      final fitted = mode == HyperBlurReconstruction.fitted;
      int length(int cells) => fitted ? cells * 2 + 1 : cells * 4;
      final width = length(field.width), height = length(field.height);
      shader
        ..setFloat(0, width.toDouble())
        ..setFloat(1, height.toDouble())
        ..setFloat(2, field.width.toDouble())
        ..setFloat(3, field.height.toDouble());
      // Full UV range, no grading or encoding, cubic reconstruction.
      for (var i = 4; i < 18; i++) {
        shader.setFloat(i, (i == 6 || i == 7) ? 1 : 0);
      }
      shader.setFloat(18, fitted ? -1 : 0);
      shader.setImageSampler(0, field);
      return _renderShaderSync(shader, width, height);
    } finally {
      field.dispose();
    }
  }

  ui.Image _runResidualAndTemporal(
    ui.Image inputCoarse, {
    required HyperBlurCoarseGrid grid,
    required bool matchPhases,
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
      final weights = HyperBlurMath.residualWeights(
        sigmaRes,
        matchPhases: matchPhases,
      );
      ui.Image filter(
        ui.FragmentShader shader,
        ui.Image source,
        bool horizontal,
      ) {
        shader
          ..setFloat(0, cw.toDouble())
          ..setFloat(1, ch.toDouble())
          ..setFloat(2, horizontal ? 1 : 0)
          ..setFloat(3, horizontal ? 0 : 1);
        for (int i = 0; i < 12; i++) {
          shader.setFloat(i + 4, i < weights.length ? weights[i] : 0);
        }
        shader.setImageSampler(0, source);
        return _renderShaderSync(shader, cw, ch);
      }

      final horiz = filter(_residualShaderH!, inputCoarse, true);
      try {
        current = filter(_residualShaderV!, horiz, false);
      } finally {
        horiz.dispose();
      }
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
    for (final reducer in _reducers) {
      reducer.dispose();
    }
    _reducers.clear();
    _residualShaderH?.dispose();
    _residualShaderV?.dispose();
    _cacheShader?.dispose();
    _temporalShader?.dispose();
    _residualShaderH = null;
    _residualShaderV = null;
    _temporalShader = null;
  }
}
