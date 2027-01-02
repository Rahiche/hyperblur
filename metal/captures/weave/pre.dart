/// Experimental two-pass wide blur for known, low-detail SDR backgrounds.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

typedef _LinearSampler =
    void Function(int, ui.Image, {ui.FilterQuality filterQuality});

/// A sparse approximation to a Gaussian with a 32-pixel output grid.
///
/// The [sigma] is in physical source pixels. Use for soft artwork. This
/// can miss highlights and flicker on repeating 2D detail. Use a dense
/// `HyperBlurAtlasPipeline` from hyperblur.dart for arbitrary content.
///
/// Call [load] once, reuse for each new source, then [dispose]. Requires a
/// Flutter engine with runtime shader support for filtered image samplers.
class HyperBlurWeave {
  HyperBlurWeave._(this.sigma, this._reduce, this._filter) {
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
  bool _disposed = false;

  /// Requested standard deviation, from 48 through 64 physical pixels.
  final double sigma;

  /// Loads the two programs. Throws [UnsupportedError] on older engines.
  ///
  /// Start at 64. At smaller widths fewer tiles contribute and the
  /// sampling pattern may become more visible.
  static Future<HyperBlurWeave> load({double sigma = 64}) async {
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

    final programs = await Future.wait([program(''), program('_filter')]);
    final reduce = programs.first.fragmentShader();
    ui.FragmentShader? filter;
    try {
      final Function bind = reduce.setImageSampler;
      if (bind is! _LinearSampler) {
        throw UnsupportedError('Weave needs filtered shader samplers');
      }
      filter = programs.last.fragmentShader();
      return HyperBlurWeave._(sigma, reduce, filter);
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
    int h,
  ) {
    final Function bind = shader.setImageSampler;
    (bind as _LinearSampler)(0, input, filterQuality: ui.FilterQuality.low);
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..shader = shader,
    );
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(w, h);
    } finally {
      picture.dispose();
    }
  }

  /// Produces a reusable field. The caller owns both source and result.
  HyperBlurWeaveField processImage(ui.Image source) {
    if (_disposed) throw StateError('Weave has been disposed');
    final w = (source.width + 31) ~/ 32, h = (source.height + 31) ~/ 32;
    _reduce
      ..setFloat(0, source.width.toDouble())
      ..setFloat(1, source.height.toDouble());
    // Extend the checker phases through the entire halo. Repeating a
    // single border tile would fail to cancel the alternating component.
    final grid = _pass(_reduce, source, w + 12, h + 12);
    try {
      _filter
        ..setFloat(0, 1 / grid.width)
        ..setFloat(1, 1 / grid.height);
      return HyperBlurWeaveField._(
        _pass(_filter, grid, w + 1, h + 1),
        source.width,
        source.height,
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

/// A Weave blur sampled at grid corners, with the first at source (0,0).
class HyperBlurWeaveField {
  HyperBlurWeaveField._(this.image, this._width, this._height);

  /// Premultiplied display-space texture. Owned by this field.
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
        destination.left - .5 * dx,
        destination.top - .5 * dy,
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
