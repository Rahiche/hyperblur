/// Experimental two-pass wide blur for SDR backgrounds.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

typedef _LinearSampler =
    void Function(int, ui.Image, {ui.FilterQuality filterQuality});

/// Source coverage for each 32×32 tile.
enum WeaveSampling {
  /// Eight complementary samples. Fast on artwork, can flash on fine detail.
  sparse,

  /// Integrate all pixels in the base level. Works on irregular dimensions.
  area,

  /// Use aligned prefiltered levels where available, otherwise use [area].
  /// Tested on Impeller Metal snapshots. Repeated 8-bit averaging can
  /// introduce small rounding biases. Use [area] for exact base coverage.
  mipmap,
}

/// An approximate Gaussian on a 32-pixel output grid.
///
/// Use [live] for changing content. [load] defaults to the original sparse
/// sampler to preserve existing artwork and field preparation behavior.
///
/// Call [load] once, reuse for each new source, then [dispose]. Requires a
/// Flutter engine with runtime shader support for filtered image samplers.
class HyperBlurWeave {
  HyperBlurWeave._(
    this.sigma,
    this._reduce,
    this._filter,
    this.combined,
    this.sampling,
  ) {
    _filter.setFloat(8, combined ? 0 : 6);
    if (combined) _residual = ui.ImageFilter.shader(_filter);
    // The 32px box and bilinear expansion contribute 1/4 tile² on
    // average. Fit the residual *truncated* distribution by moment.
    final target = sigma * sigma / 1024 - .25;
    final w = List.filled(6, 0.0);
    double lo = 0, hi = 1, sum = 0;
    for (var k = 0; k < 48; k++) {
      final lambda = (lo + hi) / 2;
      double moment = 0;
      sum = 0;
      for (var i = 0; i < 6; i++) {
        final r2 = (i + .5) * (i + .5);
        w[i] = math.exp(-lambda * r2);
        sum += w[i];
        moment += w[i] * r2;
      }
      if (moment > target * sum) {
        lo = lambda;
      } else {
        hi = lambda;
      }
    }
    for (int i = 0; i < 3; i++) {
      final p = w[2 * i] + w[2 * i + 1];
      _filter
        ..setFloat(2 + i, 2 * i + .5 + w[2 * i + 1] / p)
        ..setFloat(5 + i, p / (2 * sum));
    }
  }

  final ui.FragmentShader _reduce, _filter;
  ui.ImageFilter? _residual;
  bool _disposed = false;

  /// Whether the filter runs inside the reduction picture on Impeller.
  final bool combined;

  /// How each tile is averaged before applying the residual blur.
  final WeaveSampling sampling;
  ui.ImageFilter? _direct;

  /// Full-coverage live path. [sigma] is in source pixels.
  ///
  /// Draw the current frame with [drawLive]. No previous frame is read.
  /// Set [useMipmaps] to false for sources with unknown mipmap contents
  /// or to eliminate bias from repeated 8-bit mipmap rounding.
  static Future<HyperBlurWeave> live({
    double sigma = 64,
    bool useMipmaps = true,
  }) => load(
    sigma: sigma,
    combine: true,
    sampling: useMipmaps ? WeaveSampling.mipmap : WeaveSampling.area,
  );

  /// Requested standard deviation, from 48 through 64 physical pixels.
  final double sigma;

  /// Loads the two programs. Throws [UnsupportedError] on older engines.
  ///
  /// Start at 64. At smaller widths fewer tiles contribute and the
  /// sampling pattern may become more visible.
  ///
  /// With [combine] on Impeller, one snapshot contains both GPU stages.
  /// It retains a small halo in the output. Other renderers keep two
  /// snapshots. Check [combined] for the selected path. The two paths
  /// can differ slightly due to interpolation and rounding.
  static Future<HyperBlurWeave> load({
    double sigma = 64,
    bool combine = false,
    WeaveSampling sampling = WeaveSampling.sparse,
  }) async {
    if (!sigma.isFinite || sigma < 48 || sigma > 64) {
      throw RangeError.range(sigma, 48, 64, 'sigma');
    }
    Future<ui.FragmentProgram> program(String suffix) async {
      final path = 'shaders/hyperblur_weave$suffix.frag';
      try {
        return await ui.FragmentProgram.fromAsset('packages/hyperblur/$path');
      } catch (_) {
        return ui.FragmentProgram.fromAsset(path);
      }
    }

    final programs = await Future.wait([
      program(sampling == WeaveSampling.sparse ? '' : '_area'),
      program('_filter'),
    ]);
    final reduce = programs.first.fragmentShader();
    ui.FragmentShader? filter;
    try {
      final Function bind = reduce.setImageSampler;
      if (bind is! _LinearSampler) {
        throw UnsupportedError('Weave needs filtered shader samplers');
      }
      filter = programs.last.fragmentShader();
      return HyperBlurWeave._(
        sigma,
        reduce,
        filter,
        combine && ui.ImageFilter.isShaderFilterSupported,
        sampling,
      );
    } catch (_) {
      reduce.dispose();
      filter?.dispose();
      rethrow;
    }
  }

  static ui.Image _pass(
    ui.FragmentShader shader,
    ui.Image input,
    int w,
    int h, [
    ui.ImageFilter? filter,
  ]) {
    final Function bind = shader.setImageSampler;
    (bind as _LinearSampler)(0, input, filterQuality: ui.FilterQuality.low);
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()
        ..shader = shader
        ..imageFilter = filter,
    );
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(w, h);
    } finally {
      picture.dispose();
    }
  }

  void _configure(ui.Image source) {
    if (_disposed) throw StateError('Weave has been disposed');
    _reduce
      ..setFloat(0, source.width.toDouble())
      ..setFloat(1, source.height.toDouble());
    if (sampling == WeaveSampling.sparse) return;
    // Only descend through exact halvings in both dimensions. Otherwise
    // a phase-dependent resample can turn a one-pixel line on and off.
    final dims = source.width | source.height;
    final level = sampling == WeaveSampling.area
        ? 0
        : dims % 16 == 0
        ? 4
        : dims % 8 == 0
        ? 3
        : 0;
    _reduce.setFloat(2, level.toDouble());
    final Function bind = _reduce.setImageSampler;
    (bind as _LinearSampler)(1, source, filterQuality: ui.FilterQuality.medium);
  }

  /// Draw the blurred source at (0,0) in source pixel coordinates.
  ///
  /// On Impeller at 1:1 scale the paint reduces, filters and expands the
  /// image without a separate Dart snapshot. Use [processImage] to cache
  /// a field or draw it to multiple destinations.
  void drawLive(ui.Canvas canvas, ui.Image source) {
    if (_disposed) throw StateError('Weave has been disposed');
    final rect = ui.Rect.fromLTWH(
      0,
      0,
      source.width.toDouble(),
      source.height.toDouble(),
    );
    final matrix = canvas.getTransform();
    if (!combined ||
        !_identity(matrix) ||
        canvas.getLocalClipBounds().intersect(rect) != rect) {
      final field = processImage(source);
      try {
        field.draw(canvas, rect);
      } finally {
        field.dispose();
      }
      return;
    }
    _configure(source);
    final Function bind = _reduce.setImageSampler;
    (bind as _LinearSampler)(0, source, filterQuality: ui.FilterQuality.low);
    // Texel center 6.5 is the knot at source coordinate zero.
    _direct ??= ui.ImageFilter.compose(
      inner: _residual!,
      outer: ui.ImageFilter.matrix(
        Float64List.fromList([
          32,
          0,
          0,
          0,
          0,
          32,
          0,
          0,
          0,
          0,
          1,
          0,
          -208,
          -208,
          0,
          1,
        ]),
        filterQuality: ui.FilterQuality.low,
      ),
    );
    final w = (source.width + 31) ~/ 32 + 12,
        h = (source.height + 31) ~/ 32 + 12;
    canvas.save();
    canvas.clipRect(rect, doAntiAlias: false);
    canvas.drawRect(
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()
        ..shader = _reduce
        ..imageFilter = _direct,
    );
    canvas.restore();
  }

  static bool _identity(Float64List m) {
    for (int i = 0; i < 16; i++) {
      if (m[i] != (i % 5 == 0 ? 1 : 0)) return false;
    }
    return true;
  }

  /// Produces a reusable field. The caller owns both source and result.
  HyperBlurWeaveField processImage(ui.Image source) {
    _configure(source);
    final w = (source.width + 31) ~/ 32, h = (source.height + 31) ~/ 32;
    // Extend the checker phases through the entire halo. Repeating a
    // single border tile would fail to cancel the alternating component.
    final grid = _pass(_reduce, source, w + 12, h + 12, _residual);
    if (combined) {
      return HyperBlurWeaveField._(grid, source.width, source.height, 6.5);
    }
    try {
      _filter
        ..setFloat(0, grid.width.toDouble())
        ..setFloat(1, grid.height.toDouble());
      return HyperBlurWeaveField._(
        _pass(_filter, grid, w + 1, h + 1),
        source.width,
        source.height,
        .5,
      );
    } finally {
      grid.dispose();
    }
  }

  /// Releases shader handles. Previous fields remain usable.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _reduce.dispose();
    _filter.dispose();
  }
}

/// A Weave blur sampled at 32-pixel grid corners.
class HyperBlurWeaveField {
  HyperBlurWeaveField._(this.image, this._width, this._height, this._origin);
  final double _origin;

  /// Premultiplied display-space texture. Owned by this field.
  ///
  /// The source origin lies at texel (6,6) for a combined field or at
  /// texel (0,0) for the compact path. Use [draw] to handle the padding.
  final ui.Image image;
  final int _width, _height;

  /// Maps the full source onto [destination]. Clip before calling to
  /// reuse the blur for several panels.
  void draw(ui.Canvas canvas, ui.Rect destination) {
    if (destination.isEmpty) return;
    final dx = 32 * destination.width / _width;
    final dy = 32 * destination.height / _height;
    canvas.save();
    canvas.clipRect(destination, doAntiAlias: false);
    canvas.drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      ui.Rect.fromLTWH(
        destination.left - _origin * dx,
        destination.top - _origin * dy,
        dx * image.width,
        dy * image.height,
      ),
      ui.Paint()..filterQuality = ui.FilterQuality.low,
    );
    canvas.restore();
  }

  /// Releases the texture.
  void dispose() => image.dispose();
}
