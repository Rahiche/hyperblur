import 'dart:ui' as ui;

/// Manages loading and caching of HyperBlur's bundled Impeller/Skia shaders.
class HyperBlurShaders {
  HyperBlurShaders._();

  static const String _bnrcAsset = 'packages/hyperblur/shaders/hyperblur_bnrc.frag';
  static const String _downsampleAsset =
      'packages/hyperblur/shaders/hyperblur_downsample.frag';
  static const String _reconstructAsset =
      'packages/hyperblur/shaders/hyperblur_reconstruct.frag';
  static const String _residualAsset =
      'packages/hyperblur/shaders/hyperblur_residual.frag';
  static const String _temporalAsset =
      'packages/hyperblur/shaders/hyperblur_temporal.frag';

  static Future<ui.FragmentProgram?>? _bnrcFuture;
  static Future<ui.FragmentProgram?>? _downsampleFuture;
  static Future<ui.FragmentProgram?>? _reconstructFuture;
  static Future<ui.FragmentProgram?>? _residualFuture;
  static Future<ui.FragmentProgram?>? _temporalFuture;

  static ui.FragmentProgram? _bnrcProgram;
  static ui.FragmentProgram? _downsampleProgram;
  static ui.FragmentProgram? _reconstructProgram;
  static ui.FragmentProgram? _residualProgram;
  static ui.FragmentProgram? _temporalProgram;

  /// Cached standalone backdrop blur shader.
  static ui.FragmentProgram? get bnrcProgram => _bnrcProgram;

  /// Cached direct coarse-lattice BN-RC downsample shader.
  static ui.FragmentProgram? get downsampleProgram => _downsampleProgram;

  /// Cached 4-tap Cubic B-Spline zero-copy reconstruction shader.
  static ui.FragmentProgram? get reconstructProgram => _reconstructProgram;

  /// Cached separable variance-conserving coarse residual Gaussian shader.
  static ui.FragmentProgram? get residualProgram => _residualProgram;

  /// Cached 3×3 variance-clamped temporal EMA shader.
  static ui.FragmentProgram? get temporalProgram => _temporalProgram;

  /// Whether the active Flutter backend supports `ImageFilter.shader`.
  static bool get isShaderFilterSupported =>
      ui.ImageFilter.isShaderFilterSupported;

  /// Pre-warms all HyperBlur fragment shaders so the very first frame renders
  /// without shader compilation hitching.
  static Future<void> warmUp() async {
    await Future.wait<void>([
      loadBnrc(),
      loadDownsample(),
      loadReconstruct(),
      loadResidual(),
      loadTemporal(),
    ]);
  }

  /// Loads and caches the standalone backdrop blur shader.
  static Future<ui.FragmentProgram?> loadBnrc() {
    return _bnrcFuture ??= _loadProgram(_bnrcAsset).then((program) {
      _bnrcProgram = program;
      return program;
    });
  }

  /// Loads and caches the direct coarse-lattice BN-RC downsample shader.
  static Future<ui.FragmentProgram?> loadDownsample() {
    return _downsampleFuture ??= _loadProgram(_downsampleAsset).then((program) {
      _downsampleProgram = program;
      return program;
    });
  }

  /// Loads and caches the 4-tap Cubic B-Spline zero-copy reconstruction shader.
  static Future<ui.FragmentProgram?> loadReconstruct() {
    return _reconstructFuture ??= _loadProgram(_reconstructAsset).then((program) {
      _reconstructProgram = program;
      return program;
    });
  }

  /// Loads and caches the separable coarse residual Gaussian shader.
  static Future<ui.FragmentProgram?> loadResidual() {
    return _residualFuture ??= _loadProgram(_residualAsset).then((program) {
      _residualProgram = program;
      return program;
    });
  }

  /// Loads and caches the variance-clamped temporal EMA shader.
  static Future<ui.FragmentProgram?> loadTemporal() {
    return _temporalFuture ??= _loadProgram(_temporalAsset).then((program) {
      _temporalProgram = program;
      return program;
    });
  }

  static Future<ui.FragmentProgram?> _loadProgram(String assetKey) async {
    try {
      return await ui.FragmentProgram.fromAsset(assetKey);
    } catch (_) {
      // Fallback for local package tests where package prefix may not apply.
      final localKey = assetKey.replaceFirst('packages/hyperblur/', '');
      try {
        return await ui.FragmentProgram.fromAsset(localKey);
      } catch (_) {
        return null;
      }
    }
  }
}
