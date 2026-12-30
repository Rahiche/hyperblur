import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

/// Manages loading and caching of HyperBlur's bundled Impeller/Skia shaders.
class HyperBlurShaders {
  HyperBlurShaders._();

  static Future<ui.FragmentProgram?>? _blockFuture;
  static ui.FragmentProgram? _blockProgram;

  /// Dense factor-eight and factor-four reduction with bilinear sampling.
  static ui.FragmentProgram? get blockProgram => _blockProgram;

  /// Loads the optional bilinear reduction program.
  static Future<ui.FragmentProgram?> loadBlock() {
    return _blockFuture ??=
        _loadProgram('packages/hyperblur/shaders/hyperblur_block.frag').then((
          p,
        ) {
          if (p == null) _blockFuture = null;
          _blockProgram = p;
          return p;
        });
  }

  static Future<ui.FragmentProgram?>? _sparseFuture;
  static ui.FragmentProgram? _sparseProgram;

  /// Optional single-pass bilinear sparse reducer.
  static ui.FragmentProgram? get sparseProgram => _sparseProgram;

  /// Loads the experimental texture-sampling patterns.
  static Future<ui.FragmentProgram?> loadSparse() {
    return _sparseFuture ??=
        _loadProgram('packages/hyperblur/shaders/hyperblur_sparse.frag').then((
          program,
        ) {
          if (program == null) _sparseFuture = null;
          _sparseProgram = program;
          return program;
        });
  }

  static Future<ui.FragmentProgram?>? _panFuture;
  static ui.FragmentProgram? _panProgram;

  /// Optional reconstruction from retained cell means.
  static ui.FragmentProgram? get panProgram => _panProgram;

  /// Loads the experimental pan reconstruction shader.
  static Future<ui.FragmentProgram?> loadPan() {
    return _panFuture ??=
        _loadProgram('packages/hyperblur/shaders/hyperblur_pan.frag').then((
          program,
        ) {
          if (program == null) _panFuture = null;
          _panProgram = program;
          return program;
        });
  }

  static const String _atlasAsset =
      'packages/hyperblur/shaders/hyperblur_atlas.frag';
  static const String _bnrcAsset =
      'packages/hyperblur/shaders/hyperblur_bnrc.frag';
  static const String _downsampleAsset =
      'packages/hyperblur/shaders/hyperblur_downsample.frag';
  static const String _reconstructAsset =
      'packages/hyperblur/shaders/hyperblur_reconstruct.frag';
  static const String _residualAsset =
      'packages/hyperblur/shaders/hyperblur_residual.frag';
  static const String _temporalAsset =
      'packages/hyperblur/shaders/hyperblur_temporal.frag';

  static Future<ui.FragmentProgram?>? _atlasFuture;
  static ui.FragmentProgram? _atlasProgram;

  /// Separable multi-level residual used by the opt-in blur atlas.
  static ui.FragmentProgram? get atlasProgram => _atlasProgram;

  /// Loads both the atlas and its full-resolution input reducer.
  static Future<ui.FragmentProgram?> loadAtlas() async {
    if (await loadDownsample() == null) return null;
    return _atlasFuture ??= _loadProgram(_atlasAsset).then((program) {
      if (program == null) _atlasFuture = null;
      _atlasProgram = program;
      return program;
    });
  }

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

  /// Cached coarse field downsample shader.
  static ui.FragmentProgram? get downsampleProgram => _downsampleProgram;

  /// Cached 16-sample cubic B-spline reconstruction shader.
  static ui.FragmentProgram? get reconstructProgram => _reconstructProgram;

  /// Cached separable normalized coarse residual Gaussian shader.
  static ui.FragmentProgram? get residualProgram => _residualProgram;

  /// Cached 3×3 variance-clamped temporal EMA shader.
  static ui.FragmentProgram? get temporalProgram => _temporalProgram;

  /// Whether the active Flutter backend supports `ImageFilter.shader`.
  static bool get isShaderFilterSupported =>
      ui.ImageFilter.isShaderFilterSupported;

  /// Load the assets. Set [strict] to report missing assets to the caller.
  /// A failed load is retried on the next request.
  static Future<void> warmUp({bool strict = false}) async {
    final programs = await Future.wait([
      loadBnrc(),
      loadDownsample(),
      loadReconstruct(),
      loadResidual(),
      loadTemporal(),
      loadAtlas(),
      loadBlock(),
      loadSparse(),
      loadPan(),
    ]);
    if (strict && programs.contains(null)) {
      throw StateError(
        'One or more HyperBlur shader assets could not be loaded',
      );
    }
  }

  /// Loads and caches the standalone backdrop blur shader.
  static Future<ui.FragmentProgram?> loadBnrc() {
    return _bnrcFuture ??= _loadProgram(_bnrcAsset).then((program) {
      if (program == null) _bnrcFuture = null;
      _bnrcProgram = program;
      return program;
    });
  }

  /// Loads and caches the coarse field downsample shader.
  static Future<ui.FragmentProgram?> loadDownsample() {
    return _downsampleFuture ??= _loadProgram(_downsampleAsset).then((program) {
      if (program == null) _downsampleFuture = null;
      _downsampleProgram = program;
      return program;
    });
  }

  /// Loads and caches the 16-sample cubic B-spline reconstruction shader.
  static Future<ui.FragmentProgram?> loadReconstruct() {
    return _reconstructFuture ??= _loadProgram(_reconstructAsset).then((
      program,
    ) {
      if (program == null) _reconstructFuture = null;
      _reconstructProgram = program;
      return program;
    });
  }

  /// Loads and caches the separable coarse residual Gaussian shader.
  static Future<ui.FragmentProgram?> loadResidual() {
    return _residualFuture ??= _loadProgram(_residualAsset).then((program) {
      if (program == null) _residualFuture = null;
      _residualProgram = program;
      return program;
    });
  }

  /// Loads and caches the variance-clamped temporal EMA shader.
  static Future<ui.FragmentProgram?> loadTemporal() {
    return _temporalFuture ??= _loadProgram(_temporalAsset).then((program) {
      if (program == null) _temporalFuture = null;
      _temporalProgram = program;
      return program;
    });
  }

  /// Loads the optional analytic glass shader.
  static Future<ui.FragmentProgram?> loadGlass() =>
      _loadProgram('packages/hyperblur/shaders/hyperblur_glass.frag');

  /// Loads the experimental feed and video reducers on demand.
  static Future<List<ui.FragmentProgram>> loadStream() async {
    final programs = await Future.wait([
      for (final name in ['profile', 'mirror', 'strip'])
        _loadProgram('packages/hyperblur/shaders/hyperblur_$name.frag'),
    ]);
    if (programs.contains(null)) {
      throw StateError('Missing HyperBlur stream program');
    }
    return programs.cast<ui.FragmentProgram>();
  }

  /// Loads only the experimental two-layer transition shaders.
  static Future<List<ui.FragmentProgram>> loadBlend() async {
    final programs = await Future.wait([
      for (final name in ['moments', 'project', 'blend'])
        _loadProgram('packages/hyperblur/shaders/hyperblur_$name.frag'),
    ]);
    if (programs.contains(null)) {
      throw StateError('Missing HyperBlur transition program');
    }
    return programs.cast<ui.FragmentProgram>();
  }

  static Future<ui.FragmentProgram?> _loadProgram(String assetKey) async {
    try {
      return await ui.FragmentProgram.fromAsset(assetKey);
    } catch (_) {
      // Fallback for local package tests where package prefix may not apply.
      final localKey = assetKey.replaceFirst('packages/hyperblur/', '');
      try {
        return await ui.FragmentProgram.fromAsset(localKey);
      } catch (error) {
        debugPrint('Unable to load $assetKey or $localKey ($error)');
        return null;
      }
    }
  }
}
