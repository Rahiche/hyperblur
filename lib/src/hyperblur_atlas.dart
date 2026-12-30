import 'dart:math' as math;
import 'dart:ui' as ui;

import 'hyperblur_scale_tables.dart';
import 'hyperblur_shaders.dart';
import 'hyperblur_tier.dart';

// Earlier Flutter versions only expose the two-argument setter.
typedef _FilteredSampler =
    void Function(int, ui.Image, {ui.FilterQuality filterQuality});

/// A set of wide blurs of one full-size image, packed vertically.
///
/// Each [sigmas] entry is a physical-pixel standard deviation. The levels
/// have independent clamp borders. Draw them through different canvas clips
/// with [drawLevel], then release the returned texture with [dispose].
class HyperBlurAtlas {
  HyperBlurAtlas._(this.image, this.sigmas, this.sourceSize);

  /// Wraps an existing vertical atlas of prefiltered display-space images.
  ///
  /// Each 32-pixel grid must include two guard cells on each side and use
  /// premultiplied color. Widths describe the requested physical-pixel
  /// standard deviations. On success this object takes ownership of [image].
  factory HyperBlurAtlas.fromGuardedImage(
    ui.Image image, {
    required int sourceWidth,
    required int sourceHeight,
    required Iterable<double> sigmas,
  }) {
    final widths = List<double>.unmodifiable(sigmas);
    if (sourceWidth <= 0 ||
        sourceHeight <= 0 ||
        widths.isEmpty ||
        widths.any((s) => !s.isFinite || s <= 0) ||
        image.width != (sourceWidth + 31) ~/ 32 + 4 ||
        image.height != ((sourceHeight + 31) ~/ 32 + 4) * widths.length) {
      throw ArgumentError('Invalid atlas dimensions or widths');
    }
    return HyperBlurAtlas._(
      image,
      widths,
      ui.Size(sourceWidth.toDouble(), sourceHeight.toDouble()),
    );
  }

  /// Internal grid texture including two guard texels around each level.
  final ui.Image image;

  /// Blur widths in the order supplied to the pipeline.
  final List<double> sigmas;

  /// Physical dimensions of the unfiltered input.
  final ui.Size sourceSize;

  /// Draws the full source coordinate system scaled to [destination].
  ///
  /// For a panel, first clip the canvas to its outline. The destination
  /// stays the size of the *whole* background. Uses bilinear sampling of
  /// premultiplied display-space color. No fullscreen shader is required.
  void drawLevel(ui.Canvas canvas, int level, ui.Rect destination) {
    RangeError.checkValidIndex(level, sigmas, 'level');
    if (destination.isEmpty) return;
    final w = image.width.toDouble();
    final h = image.height / sigmas.length;
    final dx = 32 * destination.width / sourceSize.width;
    final dy = 32 * destination.height / sourceSize.height;
    // The visible rectangle is inside the source crop, so the engine can
    // sample guard pixels at either edge even on a partial last tile.
    canvas.save();
    canvas.clipRect(destination, doAntiAlias: false);
    canvas.drawImageRect(
      image,
      ui.Rect.fromLTWH(0, level * h, w, h),
      ui.Rect.fromLTWH(
        destination.left - 2 * dx,
        destination.top - 2 * dy,
        w * dx,
        h * dy,
      ),
      ui.Paint()..filterQuality = ui.FilterQuality.low,
    );
    canvas.restore();
  }

  /// Animates individual strengths on an opaque source with at most two
  /// atlas draws. Use strictly increasing [sigmas] and non-overlapping
  /// rectangular bounds in canvas coordinates. Clip the canvas to the union
  /// of any curved objects first, as for [drawRegions].
  ///
  /// Each patch interpolates adjacent prefiltered levels by *variance*.
  /// This preserves the target mean impulse variance in real arithmetic,
  /// not the entire Gaussian profile. The GPU blend has 8-bit weights.
  /// A translucent source would require a different compositing operation.
  void drawOpaqueRegions(
    ui.Canvas canvas,
    ui.Rect destination,
    Iterable<({double sigma, ui.Rect bounds})> regions,
  ) {
    if (destination.isEmpty) return;
    for (int i = 1; i < sigmas.length; i++) {
      if (sigmas[i] <= sigmas[i - 1]) {
        throw StateError('Interpolating requires strictly increasing sigmas');
      }
    }
    final lower = <({int level, ui.Rect bounds})>[];
    final upper = <({int level, ui.Rect bounds})>[];
    final colors = <ui.Color>[];
    for (final r in regions) {
      if (!r.sigma.isFinite ||
          r.sigma < sigmas.first ||
          r.sigma > sigmas.last) {
        throw RangeError.value(r.sigma, 'sigma', 'Outside atlas range');
      }
      final rect = r.bounds.intersect(destination);
      if (rect.isEmpty) continue;
      final hi = sigmas.indexWhere((s) => s >= r.sigma);
      if (sigmas[hi] == r.sigma) {
        lower.add((level: hi, bounds: rect));
        continue;
      }
      final lo = hi - 1;
      final a = sigmas[lo] * sigmas[lo];
      final b = sigmas[hi] * sigmas[hi];
      final t = (r.sigma * r.sigma - a) / (b - a);
      lower.add((level: lo, bounds: rect));
      upper.add((level: hi, bounds: rect));
      colors.add(ui.Color.fromARGB((255 * t).round(), 255, 255, 255));
    }
    _drawPieces(canvas, destination, lower, null);
    _drawPieces(canvas, destination, upper, colors);
  }

  /// Draws many rectangular pieces with a single atlas draw. Useful when
  /// different objects need different strengths from the same backdrop.
  ///
  /// [destination] locates the entire source image on the canvas. Each
  /// region uses canvas coordinates and selects an index into [sigmas].
  /// Regions are cropped to the destination. For curved objects, clip to
  /// their union first and keep their rectangular bounds disjoint. Otherwise
  /// later pieces can cover earlier objects where bounds overlap.
  void drawRegions(
    ui.Canvas canvas,
    ui.Rect destination,
    Iterable<({int level, ui.Rect bounds})> regions,
  ) {
    _drawPieces(canvas, destination, regions, null);
  }

  void _drawPieces(
    ui.Canvas canvas,
    ui.Rect destination,
    Iterable<({int level, ui.Rect bounds})> regions,
    List<ui.Color>? colors,
  ) {
    if (destination.isEmpty) return;
    final dx = 32 * destination.width / sourceSize.width;
    final dy = 32 * destination.height / sourceSize.height;
    final h = image.height ~/ sigmas.length;
    final transforms = <ui.RSTransform>[];
    final sources = <ui.Rect>[];
    for (final region in regions) {
      RangeError.checkValidIndex(region.level, sigmas, 'level');
      final rect = region.bounds.intersect(destination);
      if (rect.isEmpty) continue;
      final x = (rect.left - destination.left) / dx;
      final y = (rect.top - destination.top) / dy;
      transforms.add(ui.RSTransform(1, 0, x, y));
      sources.add(
        ui.Rect.fromLTWH(
          2 + x,
          2 + y + h * region.level,
          rect.width / dx,
          rect.height / dy,
        ),
      );
    }
    if (transforms.isEmpty) return;
    canvas.save();
    canvas.translate(destination.left, destination.top);
    canvas.scale(dx, dy);
    canvas.drawAtlas(
      image,
      transforms,
      sources,
      colors,
      colors == null ? null : ui.BlendMode.modulate,
      null,
      ui.Paint()..filterQuality = ui.FilterQuality.low,
    );
    canvas.restore();
  }

  /// Releases the GPU image. Does not affect the source.
  void dispose() => image.dispose();
}

/// Optional overlap between neighboring 32-pixel source averages.
enum HyperBlurOverlap {
  /// Each tile uses its own nonoverlapping box.
  none,

  /// Average eight 8-pixel bins with a discretized triangle.
  tent,

  /// Adjust the triangle to minimize worst tracked translation error
  /// for the phase-balanced five-level bank at equal second moment.
  fitted,
}

/// Filters a single full-size frame at one to eight strengths.
///
/// A scale-32 reduction and two packed separable passes replace one pipeline
/// per blur strength. Each pass still does work proportional to its area.
/// Intended for wide blurs on SDR UI artwork. [dense] uses two or three
/// reduction passes for full source coverage on fine detail.
/// Reuse the instance between frames and call [dispose] when done.
class HyperBlurAtlasPipeline {
  /// Fix the set of strengths, in physical pixels, for this pipeline.
  HyperBlurAtlasPipeline(
    Iterable<double> widths, {
    this.sampling = HyperBlurSampling.spectral,
    this.dense = false,
    this.bilinearReduction = false,
    this.overlap = HyperBlurOverlap.none,
  }) : sigmas = List<double>.unmodifiable(widths) {
    if (sigmas.isEmpty || sigmas.length > 8) {
      throw ArgumentError.value(
        sigmas.length,
        'widths',
        'Expected 1 to 8 levels',
      );
    }
    _taps = sigmas.map(weights).toList(growable: false);
  }

  /// Prepares four, five or seven levels for continuous [48, 104] widths.
  ///
  /// Use [HyperBlurAtlas.drawOpaqueRegions] to blend them by variance.
  /// The levels are fitted jointly. Even at a stored width the kernel
  /// differs from [weights]. The theoretical worst-case interpolation
  /// errors relative to the direct filter on the *same reduced image* are
  /// 4, 2 and 1 codes out of 255 for 4, 5 and 7 levels respectively. This
  /// excludes render target quantization, GPU arithmetic and source sampling.
  ///
  /// Defaults to dense reduction to avoid phase-aligned sampling failures.
  /// Set [truncatedGaussian] for a normalized discrete Gaussian target on
  /// the same radius-11 grid. Its parameter is chosen by second moment.
  /// This family lacks the four-phase cancellation property. Use dense
  /// reduction when selecting it. The same interpolation limits apply.
  HyperBlurAtlasPipeline.continuous({
    int levels = 7,
    bool truncatedGaussian = false,
    this.dense = true,
    this.bilinearReduction = false,
    this.overlap = HyperBlurOverlap.none,
    this.sampling = HyperBlurSampling.spectral,
  }) : sigmas = _widths(levels, truncatedGaussian) {
    final tables = truncatedGaussian ? gaussianScaleTables : scaleTables;
    _taps = [
      for (final row in tables[levels]!)
        [for (final tap in row) tap / (1 << 24)],
    ];
  }

  static List<double> _widths(int levels, bool gaussian) {
    final rows = (gaussian ? gaussianScaleTables : scaleTables)[levels];
    if (rows == null) {
      throw ArgumentError.value(levels, 'levels', 'Expected 4, 5 or 7');
    }
    return List.unmodifiable(
      rows.map((row) {
        int moment = 0;
        for (int i = 1; i < row.length; i++) {
          moment += 2 * i * i * row[i];
        }
        return math.sqrt(256 + 1024 * moment / (1 << 24));
      }),
    );
  }

  /// The requested standard deviations in display order.
  final List<double> sigmas;

  /// Scale-32 sampling pattern for the sparse path.
  final HyperBlurSampling sampling;

  /// When true, includes every source pixel instead of using sparse samples.
  final bool dense;

  /// Requests 8x then 4x dense reduction with bilinear texture lookups.
  /// Has no effect on a sparse pipeline. Falls back to explicit reads if
  /// the Flutter runtime lacks the filterQuality parameter or the shader.
  final bool bilinearReduction;

  /// For dense pipelines, average across adjacent tile boundaries using
  /// four bilinear samples per axis in the second pass. Either overlap
  /// mode implies [bilinearReduction] and adds 96 px² to mean variance.
  /// Sparse or unsupported pipelines retain their original reduction.
  final HyperBlurOverlap overlap;

  bool _usedBilinear = false;

  /// Whether the last reduction used bilinear sampling.
  bool get usedBilinearReduction => _usedBilinear;

  late final List<List<double>> _taps;
  final _reducers = <ui.FragmentShader>[];
  final _filters = <ui.FragmentShader>[];
  bool _disposed = false;

  /// One-sided taps on a fixed radius-11 grid, including the center.
  ///
  /// The symmetric maximum-entropy kernel has one quarter of its mass in
  /// each offset class modulo four. Its second moment adds to the box and
  /// bilinear tent variances to give the requested mean impulse variance.
  static List<double> weights(double sigma) {
    if (!sigma.isFinite || sigma < 48 || sigma > 104) {
      throw RangeError.range(sigma, 48, 104, 'sigma');
    }
    final target = sigma * sigma / 1024 - .25;
    final taps = List.filled(12, 0.0);
    final masses = List.filled(4, 0.0);
    double evaluate(double lambda) {
      masses.fillRange(0, 4, 0);
      for (int i = 0; i <= 11; i++) {
        final v = math.exp(-lambda * i * i);
        taps[i] = v;
        masses[i % 4] += v;
        if (i != 0) masses[-i % 4] += v;
      }
      double variance = 0;
      for (int i = 0; i <= 11; i++) {
        taps[i] /= 4 * masses[i % 4];
        variance += 2 * i * i * taps[i];
      }
      return variance;
    }

    double lo = 0, hi = 1;
    for (int k = 0; k < 48; k++) {
      final mid = (lo + hi) * .5;
      if (evaluate(mid) > target) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return List<double>.unmodifiable(taps);
  }

  /// Produces the guarded reduction only. The caller owns the result.
  /// Use this to compare filtering implementations on an identical input.
  ui.Image? reduceImage(ui.Image source) {
    final reduce = HyperBlurShaders.downsampleProgram;
    if (_disposed || reduce == null) return null;
    final block = HyperBlurShaders.blockProgram;
    if (_reducers.isEmpty &&
        dense &&
        (bilinearReduction || overlap != HyperBlurOverlap.none) &&
        block != null) {
      final shader = block.fragmentShader();
      final Function bind = shader.setImageSampler;
      if (bind is _FilteredSampler) {
        _usedBilinear = true;
        _reducers.add(shader);
      } else {
        shader.dispose();
      }
    }
    final width = (source.width + 31) ~/ 32 + 4;
    final height = (source.height + 31) ~/ 32 + 4;
    if (height * sigmas.length > 8192 || width > 8192) {
      throw ArgumentError('Atlas exceeds 8192 texels along one axis');
    }
    ui.Image current = source;
    try {
      int scale = 1, pass = 0;
      while (scale < 32) {
        final step = dense ? math.min(_usedBilinear ? 8 : 4, 32 ~/ scale) : 32;
        scale *= step;
        final pad = pass == 0 ? 64 ~/ scale : 0;
        if (pass == _reducers.length) {
          _reducers.add((_usedBilinear ? block! : reduce).fragmentShader());
        }
        final shader = _reducers[pass++]
          ..setFloat(0, current.width.toDouble())
          ..setFloat(1, current.height.toDouble())
          ..setFloat(2, step.toDouble());
        if (_usedBilinear) {
          shader.setFloat(3, pad.toDouble());
          shader.setFloat(
            4,
            step == 8
                ? 0
                : switch (overlap) {
                    HyperBlurOverlap.none => 0,
                    HyperBlurOverlap.tent => 1 / 32,
                    HyperBlurOverlap.fitted => 538306 / (1 << 24),
                  },
          );
          final Function bind = shader.setImageSampler;
          (bind as _FilteredSampler)(
            0,
            current,
            filterQuality: ui.FilterQuality.low,
          );
        } else {
          shader
            ..setFloat(3, dense ? 0 : 2)
            ..setFloat(4, 0)
            ..setFloat(5, 0)
            ..setFloat(6, pad.toDouble())
            ..setFloat(7, sampling == HyperBlurSampling.spectral ? 1 : 0)
            ..setImageSampler(0, current);
        }
        final w = (current.width + step - 1) ~/ step + 2 * pad;
        final h = (current.height + step - 1) ~/ step + 2 * pad;
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawRect(
          ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
          ui.Paint()..shader = shader,
        );
        final next = _finish(recorder, w, h);
        if (!identical(current, source)) current.dispose();
        current = next;
      }
      assert(current.width == width && current.height == height);
      return current;
    } catch (_) {
      if (!identical(current, source)) current.dispose();
      rethrow;
    }
  }

  /// Reads the caller-owned image once for reduction. Returns null before
  /// shader warm-up or after disposal. The caller owns the resulting atlas.
  HyperBlurAtlas? processImage(ui.Image source) {
    final filter = HyperBlurShaders.atlasProgram;
    if (_disposed || filter == null) return null;
    final reduced = reduceImage(source);
    if (reduced == null) return null;
    final width = reduced.width, height = reduced.height;
    final size = ui.Size(source.width.toDouble(), source.height.toDouble());
    ui.Image current = reduced;
    try {
      for (int axis = 0; axis < 2; axis++) {
        final recorder = ui.PictureRecorder();
        if (axis == _filters.length) {
          final shader = filter.fragmentShader();
          for (int k = 0; k < 8; k++) {
            for (int t = 0; t < 12; t++) {
              shader.setFloat(
                4 + k * 12 + t,
                k < sigmas.length ? _taps[k][t] : 0,
              );
            }
          }
          _filters.add(shader);
        }
        final shader = _filters[axis]
          ..setFloat(0, width.toDouble())
          ..setFloat(1, height.toDouble())
          ..setFloat(2, sigmas.length.toDouble())
          ..setFloat(3, axis.toDouble())
          ..setImageSampler(0, current);
        ui.Canvas(recorder).drawRect(
          ui.Rect.fromLTWH(
            0,
            0,
            width.toDouble(),
            (height * sigmas.length).toDouble(),
          ),
          ui.Paint()..shader = shader,
        );
        final next = _finish(recorder, width, height * sigmas.length);
        current.dispose();
        current = next;
      }
      final result = HyperBlurAtlas._(current, sigmas, size);
      current = source;
      return result;
    } finally {
      if (!identical(current, source)) current.dispose();
    }
  }

  static ui.Image _finish(ui.PictureRecorder recorder, int w, int h) {
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(w, h);
    } finally {
      picture.dispose();
    }
  }

  /// Frees cached shader handles. Existing atlases remain caller-owned.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final s in [..._reducers, ..._filters]) {
      s.dispose();
    }
    _filters.clear();
    _reducers.clear();
  }
}
