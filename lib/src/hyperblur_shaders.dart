import 'dart:ui' as ui;

/// Manages loading and caching of HyperBlur's bundled Impeller/Skia shaders.
class HyperBlurShaders {
  HyperBlurShaders._();

  static const String _bnrcAsset = 'packages/hyperblur/shaders/hyperblur_bnrc.frag';
  static const String _reconstructAsset =
      'packages/hyperblur/shaders/hyperblur_reconstruct.frag';
  static const String _residualAsset =
      'packages/hyperblur/shaders/hyperblur_residual.frag';

  static Future<ui.FragmentProgram?>? _bnrcFuture;
  static Future<ui.FragmentProgram?>? _reconstructFuture;
  static Future<ui.FragmentProgram?>? _residualFuture;

  static ui.FragmentProgram? _bnrcProgram;
  static ui.FragmentProgram? _reconstructProgram;
  static ui.FragmentProgram? _residualProgram;

  /// Whether the cached BN-RC backdrop shader is ready synchronously.
  static ui.FragmentProgram? get bnrcProgram => _bnrcProgram;

  /// Whether the cached 4-tap Cubic B-Spline reconstruction shader is ready.
  static ui.FragmentProgram? get reconstructProgram => _reconstructProgram;

  /// Whether the cached 2D residual Gaussian shader is ready.
  static ui.FragmentProgram? get residualProgram => _residualProgram;

  /// Whether the active Flutter backend supports `ImageFilter.shader`.
  static bool get isShaderFilterSupported =>
      ui.ImageFilter.isShaderFilterSupported;

  /// Pre-warms all HyperBlur fragment shaders so the very first frame renders
  /// without shader compilation hitching.
  static Future<void> warmUp() async {
    await Future.wait<void>([
      loadBnrc(),
      loadReconstruct(),
      loadResidual(),
    ]);
  }

  /// Loads and caches the BN-RC single-pass backdrop blur shader.
  static Future<ui.FragmentProgram?> loadBnrc() {
    return _bnrcFuture ??= _loadProgram(_bnrcAsset).then((program) {
      _bnrcProgram = program;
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

  /// Loads and caches the coarse 2D residual Gaussian shader.
  static Future<ui.FragmentProgram?> loadResidual() {
    return _residualFuture ??= _loadProgram(_residualAsset).then((program) {
      _residualProgram = program;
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
