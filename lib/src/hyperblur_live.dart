part of 'hyperblur_atlas.dart';

/// A current full-resolution background and its blur levels. The caller
/// owns this frame and must dispose it after recording the draw.
///
/// Prefer this path when all visible layers change together. For a feed of
/// independently reusable images see [HyperBlurStream] instead.
class HyperBlurLiveFrame {
  HyperBlurLiveFrame._(this.background, this.atlas);
  final ui.Image background;
  final HyperBlurAtlas atlas;
  bool _disposed = false;

  /// Record all layers directly into one physical-pixel viewport, once.
  /// Draw in source pixels. No intermediate card images are required.
  /// Call [HyperBlurShaders.warmUp] before the first frame.
  static HyperBlurLiveFrame record(
    HyperBlurAtlasPipeline pipeline, {
    required int width,
    required int height,
    required void Function(ui.Canvas canvas) paint,
  }) {
    if (width <= 0 || height <= 0) {
      throw ArgumentError('Expected positive viewport dimensions');
    }
    final recorder = ui.PictureRecorder();
    try {
      paint(ui.Canvas(recorder));
    } catch (_) {
      recorder.endRecording().dispose();
      rethrow;
    }
    return _take(
      pipeline,
      HyperBlurAtlasPipeline._finish(recorder, width, height),
    );
  }

  /// Use the current Flutter image directly. The caller retains its handle.
  /// This clones the handle without copying or rescaling the pixels.
  static HyperBlurLiveFrame fromImage(
    HyperBlurAtlasPipeline pipeline,
    ui.Image image,
  ) => _take(pipeline, image.clone());

  static HyperBlurLiveFrame _take(
    HyperBlurAtlasPipeline pipeline,
    ui.Image image,
  ) {
    try {
      final atlas = pipeline.processImage(image);
      if (atlas == null) {
        throw StateError('Warm up a live pipeline before drawing');
      }
      return HyperBlurLiveFrame._(image, atlas);
    } catch (_) {
      image.dispose();
      rethrow;
    }
  }

  /// Draw the full-size source behind the glass.
  void drawBackground(ui.Canvas canvas, ui.Rect destination) {
    if (_disposed) throw StateError('Disposed live frame');
    canvas.drawImageRect(
      background,
      ui.Offset.zero & atlas.sourceSize,
      destination,
      ui.Paint()..filterQuality = ui.FilterQuality.none,
    );
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    atlas.dispose();
    background.dispose();
  }
}

/// Two liquid lobes sharing a Cassini outline. Use design-space coordinates
/// for geometry, radians for [angle] and physical source pixels for [sigma].
class HyperBlurDrop {
  const HyperBlurDrop({
    required this.center,
    required this.radius,
    required this.halfSeparation,
    required this.sigma,
    this.angle = 0,
    this.clip,
  });
  final ui.Offset center;
  final double radius, halfSeparation, sigma, angle;

  /// Optional design-space clip. This clips the rim too.
  final ui.Rect? clip;

  /// Conservative area of the analytic fill, rim and antialias fringe.
  ui.Rect bounds(double unitsPerPixel) {
    _check();
    if (!unitsPerPixel.isFinite || unitsPerPixel <= 0) {
      throw ArgumentError.value(unitsPerPixel, 'unitsPerPixel');
    }
    return _bounds(unitsPerPixel, math.cos(angle), math.sin(angle));
  }

  void _check() {
    if (!center.isFinite ||
        !angle.isFinite ||
        radius <= 0 ||
        !radius.isFinite ||
        halfSeparation < 0 ||
        !halfSeparation.isFinite ||
        !sigma.isFinite ||
        clip?.isFinite == false) {
      throw ArgumentError('Invalid glass geometry');
    }
  }

  ui.Rect _bounds(double units, double co, double si) {
    final a2 = halfSeparation * halfSeparation;
    final b4 = radius * radius * (4 * a2 + radius * radius);
    final b2 = math.sqrt(b4);
    // With F = x²+y²+a²-root, |grad(F)/2|² <= F+B. Account for
    // the shader's 1e-5 gradient floor as well as the outer rim.
    final b = math.max(1e-5, a2 == 0 ? b2 : math.min(b2, b4 / (4 * a2)));
    final d = 1.8 + .6 * units;
    final e = 2 * d * (d + math.sqrt(d * d + b));
    final radial = math.sqrt(a2 + e + math.sqrt(b4 + 4 * a2 * e));
    final across = math.sqrt(e + b);
    final x = math.min(radial, co.abs() * radial + si.abs() * across) + units;
    final y = math.min(radial, si.abs() * radial + co.abs() * across) + units;
    final r = ui.Rect.fromCenter(center: center, width: 2 * x, height: 2 * y);
    return clip == null ? r : r.intersect(clip!);
  }
}

/// Reusable analytic glass painter for full-frame atlases. Each pair uses
/// one bounded quad, with tint, rim and blur evaluated in a single shader.
/// Use one painter per simultaneously recorded batch, then [dispose].
class HyperBlurDropPainter {
  HyperBlurDropPainter._(this._program);
  final ui.FragmentProgram _program;
  final _shaders = <ui.FragmentShader>[];
  bool _disposed = false;

  /// Returns null when filtered samplers or the shader are unavailable.
  static Future<HyperBlurDropPainter?> create() async {
    final program = await HyperBlurShaders.loadGlass();
    if (program == null) return null;
    final probe = program.fragmentShader();
    final Function bind = probe.setImageSampler;
    probe.dispose();
    return bind is _FilteredSampler ? HyperBlurDropPainter._(program) : null;
  }

  /// Maps the design rectangle to [destination]. Omit [designSize] to
  /// use destination-local coordinates. Give each pair an optional clip to
  /// contain neighboring glints. The background must be drawn separately.
  void draw(
    ui.Canvas canvas,
    HyperBlurAtlas atlas,
    ui.Rect destination,
    Iterable<HyperBlurDrop> drops, {
    ui.Size? designSize,
    bool bounded = true,
  }) {
    if (_disposed) throw StateError('Disposed glass painter');
    final design = designSize ?? destination.size;
    if (!destination.isFinite ||
        !design.isFinite ||
        design.isEmpty ||
        destination.isEmpty ||
        atlas._window != null) {
      throw ArgumentError(
        'Expected a full atlas and finite nonempty rectangles',
      );
    }
    final widths = atlas.sigmas;
    for (int k = 1; k < widths.length; k++) {
      if (widths[k] <= widths[k - 1]) {
        throw StateError('Expected increasing blur widths');
      }
    }
    final sx = destination.width / design.width,
        sy = destination.height / design.height;
    final w = atlas.sourceSize.width, h = atlas.sourceSize.height;
    final units = design.width / w;
    final texture = atlas.image, strip = texture.height / widths.length;
    final rect = ui.Offset.zero & design;
    final ink = ui.Paint();
    int used = 0;
    canvas.save();
    try {
      canvas.translate(destination.left, destination.top);
      for (final drop in drops) {
        drop._check();
        if (drop.sigma < widths.first || drop.sigma > widths.last) {
          throw RangeError.value(drop.sigma, 'sigma', 'Outside atlas range');
        }
        final co = math.cos(drop.angle), si = math.sin(drop.angle);
        final bounds = rect.intersect(
          bounded ? drop._bounds(units, co, si) : drop.clip ?? rect,
        );
        if (bounds.isEmpty) continue;
        int lo = 0;
        while (lo + 2 < widths.length && widths[lo + 1] < drop.sigma) {
          lo++;
        }
        final a = widths[lo] * widths[lo];
        final b = widths.length == 1 ? a : widths[lo + 1] * widths[lo + 1];
        final t = b == a
            ? 0.0
            : ((drop.sigma * drop.sigma - a) / (b - a) * 255).round() / 255;
        if (used == _shaders.length) _shaders.add(_program.fragmentShader());
        final a2 = drop.halfSeparation * drop.halfSeparation;
        final r2 = drop.radius * drop.radius;
        final shader = _shaders[used++]
          ..setFloat(0, 1 / sx)
          ..setFloat(1, 1 / sy)
          ..setFloat(2, w / design.width / 32)
          ..setFloat(3, h / design.height / 32)
          ..setFloat(4, drop.center.dx)
          ..setFloat(5, drop.center.dy)
          ..setFloat(6, co)
          ..setFloat(7, si)
          ..setFloat(8, a2)
          ..setFloat(9, r2 * (4 * a2 + r2))
          ..setFloat(10, units)
          ..setFloat(11, texture.width.toDouble())
          ..setFloat(12, texture.height.toDouble())
          ..setFloat(13, lo * strip)
          ..setFloat(14, widths.length == 1 ? 0 : strip)
          ..setFloat(15, t)
          ..setFloat(16, design.width)
          ..setFloat(17, design.height);
        final Function bind = shader.setImageSampler;
        (bind as _FilteredSampler)(
          0,
          texture,
          filterQuality: ui.FilterQuality.low,
        );
        canvas.drawRect(
          ui.Rect.fromLTRB(
            bounds.left * sx,
            bounds.top * sy,
            bounds.right * sx,
            bounds.bottom * sy,
          ),
          ink..shader = shader,
        );
      }
    } finally {
      canvas.restore();
      while (_shaders.length > used) {
        _shaders.removeLast().dispose();
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final shader in _shaders) {
      shader.dispose();
    }
    _shaders.clear();
  }
}
