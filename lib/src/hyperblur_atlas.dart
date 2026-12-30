import 'dart:math' as math;
import 'dart:ui' as ui;

import 'hyperblur_scale_tables.dart';
import 'hyperblur_shaders.dart';
import 'hyperblur_tier.dart';

part 'hyperblur_cache.dart';
part 'hyperblur_blend.dart';
part 'hyperblur_pan.dart';
part 'hyperblur_stream.dart';
part 'hyperblur_live.dart';

// Earlier Flutter versions only expose the two-argument setter.
typedef _FilteredSampler =
    void Function(int, ui.Image, {ui.FilterQuality filterQuality});

/// A set of wide blurs of one full-size image, packed vertically.
///
/// Each [sigmas] entry is a physical-pixel standard deviation. The levels
/// have independent clamp borders. Draw them through different canvas clips
/// with [drawLevel], then release the returned texture with [dispose].
class HyperBlurAtlas {
  HyperBlurAtlas._(this.image, this.sigmas, this.sourceSize, [this._window]);

  final _Window? _window;

  /// Usable part of the source, in physical pixels.
  ui.Rect get coverage => _window?.bounds ?? ui.Offset.zero & sourceSize;

  ui.Rect _clip(ui.Rect destination) {
    final window = _window;
    if (window == null) return destination;
    final r = window.bounds;
    final sx = destination.width / sourceSize.width;
    final sy = destination.height / sourceSize.height;
    return ui.Rect.fromLTRB(
      destination.left + sx * r.left,
      destination.top + sy * r.top,
      destination.left + sx * r.right,
      destination.top + sy * r.bottom,
    );
  }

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
    canvas.clipRect(_clip(destination), doAntiAlias: false);
    canvas.drawImageRect(
      image,
      ui.Rect.fromLTWH(0, level * h, w, h),
      ui.Rect.fromLTWH(
        destination.left + ((_window?.x ?? 0) - 2) * dx,
        destination.top + ((_window?.y ?? 0) - 2) * dy,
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
    final clip = _clip(destination);
    for (final region in regions) {
      RangeError.checkValidIndex(region.level, sigmas, 'level');
      final rect = region.bounds.intersect(clip);
      if (rect.isEmpty) continue;
      final x = (rect.left - destination.left) / dx;
      final y = (rect.top - destination.top) / dy;
      transforms.add(ui.RSTransform(1, 0, x, y));
      sources.add(
        ui.Rect.fromLTWH(
          2 + x - (_window?.x ?? 0),
          2 + y + h * region.level - (_window?.y ?? 0),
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

// Coarse indices in the original guarded grid. Keep the sampling phase
// tied to the background even while the visible region is moving.
typedef _Window = ({ui.Rect bounds, int x, int y, int width, int height});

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

/// Experimental patterns of 2×2 bilinear footprints per 32×32 tile.
/// All can alias. Avoid text, fine patterns and content of unknown origin.
enum HyperBlurSparsePattern {
  /// The periodic spectral pattern, using 16 linear lookups.
  spectral,

  /// A tile-dependent offset in each of 16 strata. Covers every row and
  /// column once in footprint units, without the short spectral period.
  shuffled,

  /// Eight strata. Even isolated thin lines can be missed.
  eight,

  /// Sixteen reads. Minimizes worst mixed-difference error over all
  /// XOR shifts of a 16-column permutation. See the scope in RESULTS.md.
  /// A matching 128-pixel texture can cause extreme flicker.
  minimax,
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
  }) : experimentalPattern = null,
       sigmas = List<double>.unmodifiable(widths) {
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
    bool dense = true,
    bool bilinearReduction = false,
    HyperBlurOverlap overlap = HyperBlurOverlap.none,
    HyperBlurSampling sampling = HyperBlurSampling.spectral,
  }) : this._continuous(
         levels,
         truncatedGaussian,
         dense,
         bilinearReduction,
         overlap,
         sampling,
         null,
       );

  /// Opt-in approximation for wide blur on known, low-detail backgrounds.
  /// Reads 64 or 32 of 1024 source pixels per full tile. A matching input
  /// can flash from white to black during translation. No temporal history.
  /// Call [HyperBlurShaders.warmUp] first. If filtered samplers or the
  /// shader are unavailable, uses dense reduction. Inspect [usedSparsePattern].
  HyperBlurAtlasPipeline.experimental({
    int levels = 5,
    HyperBlurSparsePattern pattern = HyperBlurSparsePattern.shuffled,
  }) : this._continuous(
         levels,
         false,
         false,
         false,
         HyperBlurOverlap.none,
         HyperBlurSampling.spectral,
         pattern,
       );

  HyperBlurAtlasPipeline._continuous(
    int levels,
    bool truncatedGaussian,
    this.dense,
    this.bilinearReduction,
    this.overlap,
    this.sampling,
    this.experimentalPattern,
  ) : sigmas = _widths(levels, truncatedGaussian) {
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

  /// Pattern requested with [HyperBlurAtlasPipeline.experimental].
  final HyperBlurSparsePattern? experimentalPattern;

  /// Active experimental pattern, or null before use or on dense fallback.
  HyperBlurSparsePattern? get usedSparsePattern =>
      _usedBilinear ? experimentalPattern : null;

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
  ui.Image? reduceImage(ui.Image source) => _reduce(source, null);

  ui.Image? _reduce(
    ui.Image source,
    _Window? window, [
    HyperBlurPanCache? pan,
  ]) {
    final reduce = HyperBlurShaders.downsampleProgram;
    if (_disposed || reduce == null) return null;
    final sparse = HyperBlurShaders.sparseProgram;
    if (_reducers.isEmpty && experimentalPattern != null && sparse != null) {
      final shader = sparse.fragmentShader();
      final Function bind = shader.setImageSampler;
      if (bind is _FilteredSampler) {
        _usedBilinear = true;
        _reducers.add(shader);
      } else {
        shader.dispose();
      }
    }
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
    final width = window?.width ?? (source.width + 31) ~/ 32 + 4;
    final height = window?.height ?? (source.height + 31) ~/ 32 + 4;
    if (height * sigmas.length > 8192 || width > 8192) {
      throw ArgumentError('Atlas exceeds 8192 texels along one axis');
    }
    final pattern = usedSparsePattern;
    if (pattern != null) {
      final shader = _reducers.single
        ..setFloat(0, source.width.toDouble())
        ..setFloat(1, source.height.toDouble())
        ..setFloat(2, pattern.index.toDouble())
        ..setFloat(3, window?.x.toDouble() ?? 0)
        ..setFloat(4, window?.y.toDouble() ?? 0);
      final Function bind = shader.setImageSampler;
      (bind as _FilteredSampler)(
        0,
        source,
        filterQuality: ui.FilterQuality.low,
      );
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawRect(
        ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        ui.Paint()..shader = shader,
      );
      return _finish(recorder, width, height);
    }
    final useDense = dense || experimentalPattern != null;
    ui.Image current = source;
    try {
      int scale = 1, pass = 0;
      while (scale < 32) {
        final step = useDense
            ? math.min(_usedBilinear ? 8 : 4, 32 ~/ scale)
            : 32;
        scale *= step;
        final pad = pass == 0 ? 64 ~/ scale : 0;
        if (pass == _reducers.length) {
          _reducers.add((_usedBilinear ? block! : reduce).fragmentShader());
        }
        final shader = _reducers[pass++]
          ..setFloat(0, current.width.toDouble())
          ..setFloat(1, current.height.toDouble())
          ..setFloat(2, step.toDouble());
        final offset = _usedBilinear ? 5 : 8;
        final factor = 32 ~/ scale;
        final x = pass == 1 ? (window?.x ?? 0) * factor : 0;
        final y = pass == 1 ? (window?.y ?? 0) * factor : 0;
        shader
          ..setFloat(offset, x.toDouble())
          ..setFloat(offset + 1, y.toDouble());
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
            ..setFloat(3, useDense ? 0 : 2)
            ..setFloat(4, 0)
            ..setFloat(5, 0)
            ..setFloat(6, pad.toDouble())
            ..setFloat(7, sampling == HyperBlurSampling.spectral ? 1 : 0)
            ..setImageSampler(0, current);
        }
        // Keep the true extent of a partial tile at the far edge.
        final w = math.min(
          width * factor,
          (current.width + step - 1) ~/ step + 2 * pad - x,
        );
        final h = math.min(
          height * factor,
          (current.height + step - 1) ~/ step + 2 * pad - y,
        );
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        final bounds = ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
        final paint = ui.Paint()..shader = shader;
        if (pass == 1 && pan != null) {
          pan._draw(canvas, bounds, paint, step);
        } else {
          canvas.drawRect(bounds, paint);
        }
        final next = _finish(recorder, w, h);
        if (pass == 1 && pan != null) pan._commit(next);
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
  HyperBlurAtlas? processImage(ui.Image source) => _process(source, null);

  /// Prepares just the source neighborhood needed inside [bounds], given
  /// in physical source pixels. Intersects with the source and rejects
  /// empty or nonfinite regions. Pass the full destination to the draw
  /// methods as usual. They clip to [HyperBlurAtlas.coverage].
  ///
  /// Useful for a toolbar or a cluster of glass panels. Use [processImage]
  /// when the panels span most of the frame or a static atlas can be reused.
  HyperBlurAtlas? processRegion(ui.Image source, ui.Rect bounds) {
    final frame = ui.Rect.fromLTWH(
      0,
      0,
      source.width.toDouble(),
      source.height.toDouble(),
    );
    final rect = frame.intersect(bounds);
    if (!bounds.isFinite || rect.isEmpty) {
      throw ArgumentError.value(
        bounds,
        'bounds',
        'Expected a visible finite region',
      );
    }
    // Position p uses grid coordinate p/32 + 1.5. Include both linear
    // neighbors, all 11 symmetric taps, and any overlapping reduction bins.
    final margin = overlap == HyperBlurOverlap.none ? 11 : 12;
    int start(double p) => math.max(0, (p / 32 + 1.5).floor() - margin);
    int end(double p, int size) =>
        math.min((size + 31) ~/ 32 + 4, (p / 32 + 1.5).ceil() + 1 + margin);
    final x = start(rect.left), y = start(rect.top);
    return _process(source, (
      bounds: rect,
      x: x,
      y: y,
      width: end(rect.right, source.width) - x,
      height: end(rect.bottom, source.height) - y,
    ));
  }

  HyperBlurAtlas? _process(ui.Image source, _Window? window) {
    final filter = HyperBlurShaders.atlasProgram;
    if (_disposed || filter == null) return null;
    final reduced = _reduce(source, window);
    if (reduced == null) return null;
    final size = ui.Size(source.width.toDouble(), source.height.toDouble());
    return _filter(reduced, size, filter, window);
  }

  /// Filters a caller-owned grid with two guard cells on each side,
  /// as produced by [reduceImage] or [HyperBlurBlend.reduce].
  /// Returns null if disposed or the atlas program is unavailable.
  HyperBlurAtlas? filterReduced(
    ui.Image grid, {
    required int sourceWidth,
    required int sourceHeight,
  }) {
    final filter = HyperBlurShaders.atlasProgram;
    if (_disposed || filter == null) return null;
    if (sourceWidth <= 0 ||
        sourceHeight <= 0 ||
        grid.width != (sourceWidth + 31) ~/ 32 + 4 ||
        grid.height != (sourceHeight + 31) ~/ 32 + 4 ||
        grid.height * sigmas.length > 8192 ||
        grid.width > 8192) {
      throw ArgumentError('Invalid guarded grid or source size');
    }
    return _filter(
      grid.clone(),
      ui.Size(sourceWidth.toDouble(), sourceHeight.toDouble()),
      filter,
      null,
    );
  }

  ui.FragmentShader _axisShader(ui.FragmentProgram filter, int axis) {
    while (_filters.length <= axis) {
      final shader = filter.fragmentShader();
      for (int k = 0; k < 8; k++) {
        for (int t = 0; t < 12; t++) {
          shader.setFloat(4 + k * 12 + t, k < sigmas.length ? _taps[k][t] : 0);
        }
      }
      shader.setFloat(2, sigmas.length.toDouble());
      shader.setFloat(3, _filters.length.toDouble());
      _filters.add(shader);
    }
    return _filters[axis];
  }

  ui.ImageFilter? _joined;

  /// Try to record both filter directions in a single atlas snapshot.
  /// Call after warm-up and before processing the first image. Impeller
  /// supplies the intermediate texture and its physical dimensions.
  /// A false return keeps the two-snapshot path active.
  bool enableCombinedFilter() {
    if (_disposed) throw StateError('Disposed pipeline');
    if (_joined != null) return true;
    if (_filters.isNotEmpty) throw StateError('Configure before first use');
    final program = HyperBlurShaders.atlasProgram;
    if (!ui.ImageFilter.isShaderFilterSupported || program == null) {
      return false;
    }
    final vertical = _axisShader(program, 1)..setFloat(3, 2);
    _joined = ui.ImageFilter.shader(vertical);
    return true;
  }

  // Consumes the grid handle, including on error.
  HyperBlurAtlas _filter(
    ui.Image reduced,
    ui.Size size,
    ui.FragmentProgram filter,
    _Window? window,
  ) {
    final width = reduced.width, height = reduced.height;
    ui.Image current = reduced;
    try {
      final passes = _joined == null ? 2 : 1;
      for (int axis = 0; axis < passes; axis++) {
        final recorder = ui.PictureRecorder();
        final shader = _axisShader(filter, axis)
          ..setFloat(0, width.toDouble())
          ..setFloat(1, height.toDouble())
          ..setImageSampler(0, current);
        ui.Canvas(recorder).drawRect(
          ui.Rect.fromLTWH(
            0,
            0,
            width.toDouble(),
            (height * sigmas.length).toDouble(),
          ),
          ui.Paint()
            ..shader = shader
            ..imageFilter = _joined,
        );
        final next = _finish(recorder, width, height * sigmas.length);
        current.dispose();
        current = next;
      }
      return HyperBlurAtlas._(current, sigmas, size, window);
    } catch (_) {
      current.dispose();
      rethrow;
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
    _joined = null;
    _filters.clear();
    _reducers.clear();
  }
}
