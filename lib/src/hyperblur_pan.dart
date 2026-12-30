part of 'hyperblur_atlas.dart';

/// How to handle motion between exact first-pass alignments.
enum HyperBlurPanMode {
  /// Round to the nearest alignment. Can hold a moving edge, then jump.
  snap,

  /// Assume each 8×8 cell is uniform. Smooth on ramps, weaker worst case.
  linear,

  /// Use the midpoint of the feasible strip sums in every 8×8 cell.
  midpoint,
}

/// Reuses aligned averages during a known integer translation of an SDR image.
///
/// The input remains full size. Only pixels newly entering the viewport may
/// change independently. Call [reset] for any other changes, including fixed
/// overlays, text reflow, subpixel motion or an uncertain displacement.
/// Composite foreground controls after the blur. Use a separate instance for
/// each sequence, warm up [HyperBlurShaders] first and call [dispose] at exit.
///
/// The extra error is relative to a fresh dense box atlas in real arithmetic.
/// GPU rounding, color conversion and display composition are excluded.
/// See Section 7.21 of RESULTS.md for the proof and comparison with fresh grids.
class HyperBlurPanCache {
  /// By default only reuse exact alignments. With five levels, [tolerance]
  /// of 8 permits four axial pixels of residual motion. Interpolated
  /// modes require an 8-pixel first pass and one aligned axis. Otherwise
  /// an inexact displacement triggers a fresh reduction.
  HyperBlurPanCache({
    int levels = 5,
    this.tolerance = 0,
    this.mode = HyperBlurPanMode.snap,
  }) : _pipeline = HyperBlurAtlasPipeline.continuous(
         levels: levels,
         bilinearReduction: true,
       ) {
    if (!tolerance.isFinite || tolerance < 0 || tolerance > 255) {
      throw RangeError.range(tolerance, 0, 255, 'tolerance');
    }
  }

  /// Maximum extra absolute error per premultiplied channel, in 0–255 units.
  final double tolerance;

  /// Strategy for displacements between first-pass grid points.
  final HyperBlurPanMode mode;
  final HyperBlurAtlasPipeline _pipeline;
  ui.FragmentShader? _shader;
  ui.Image? _anchor;
  ui.Size _size = ui.Size.zero;
  ui.Rect _valid = ui.Rect.zero;
  int _x = 0, _y = 0;
  double _bound = 0;
  ui.Rect _reused = ui.Rect.zero;

  /// Bound for the most recent output, before numerical rounding.
  double get lastBound => _bound;

  /// Portion of the current full-size source reused, in physical pixels.
  ui.Rect get reusedRegion => _reused;

  /// True for the 8×8 first pass. Older engines may use a 4×4 pass.
  bool get usedBilinearReduction => _pipeline.usedBilinearReduction;

  /// The worst ideal error per pixel of residual Manhattan distance.
  double get codesPerPixel =>
      _pipeline._taps.map((row) => row.first).reduce(math.max) * 255 / 32;

  /// The overlapping pixels must satisfy current(x,y) = previous(x+dx,y+dy).
  /// Shifts are physical pixels relative to the preceding call. The initial
  /// call and size changes always render from scratch. Dispose the result.
  HyperBlurAtlas? update(ui.Image source, {required int dx, required int dy}) {
    final program = HyperBlurShaders.atlasProgram;
    if (program == null || _pipeline._disposed) {
      reset();
      return null;
    }
    final grid = reduceImage(source, dx: dx, dy: dy);
    if (grid == null) return null;
    try {
      return _pipeline._filter(grid, _size, program, null);
    } catch (_) {
      reset();
      rethrow;
    }
  }

  /// Updates the same history as [update] but returns just the guarded grid
  /// for a custom downstream filter. The caller owns the image. [lastBound]
  /// applies only after the fitted filter, never to individual grid pixels.
  ui.Image? reduceImage(ui.Image source, {required int dx, required int dy}) {
    final size = ui.Size(source.width.toDouble(), source.height.toDouble());
    if (_size != size ||
        dx <= -source.width ||
        dx >= source.width ||
        dy <= -source.height ||
        dy >= source.height) {
      reset();
    }
    _size = size;
    final frame = ui.Offset.zero & size;
    if (_anchor != null) {
      _x += dx;
      _y += dy;
      // In anchor coordinates, keep only pixels which have never gone
      // off-screen. A reversal does not restore previously occluded data.
      _valid = _valid.intersect(
        frame.shift(ui.Offset(_x.toDouble(), _y.toDouble())),
      );
    }
    _bound = 0;
    _reused = ui.Rect.zero;
    try {
      final grid = _pipeline._reduce(source, null, this);
      if (grid == null) reset();
      return grid;
    } catch (_) {
      reset();
      rethrow;
    }
  }

  void _draw(ui.Canvas c, ui.Rect bounds, ui.Paint shader, int step) {
    final old = _anchor;
    final x = (_x / step).round() * step;
    final y = (_y / step).round() * step;
    final residual = (_x - x).abs() + (_y - y).abs();
    final interpolating = mode != HyperBlurPanMode.snap && residual != 0;
    final error =
        residual *
        codesPerPixel *
        (mode == HyperBlurPanMode.linear ? 2 * (1 - residual / step) : 1);
    final offset = ui.Offset(x.toDouble(), y.toDouble());
    var r = _valid.shift(-offset).intersect(ui.Offset.zero & _size);
    if (interpolating) {
      if (step != 8 ||
          (_x != x && _y != y) ||
          HyperBlurShaders.panProgram == null) {
        c.drawRect(bounds, shader);
        return;
      }
      // Both adjacent alignments must have survived every prior pan.
      final other = ui.Offset(
        (x + (_x - x).sign * step).toDouble(),
        (y + (_y - y).sign * step).toDouble(),
      );
      r = r.intersect(_valid.shift(-other));
    }
    final keep = ui.Rect.fromLTRB(
      (r.left / 32).ceil() * 32.0,
      (r.top / 32).ceil() * 32.0,
      (r.right / 32).floor() * 32.0,
      (r.bottom / 32).floor() * 32.0,
    );
    if (old == null || keep.isEmpty || error > tolerance) {
      c.drawRect(bounds, shader);
      return;
    }
    _reused = keep;
    _bound = error;
    final dst = ui.Rect.fromLTWH(
      (keep.left + 64) / step,
      (keep.top + 64) / step,
      keep.width / step,
      keep.height / step,
    );
    if (!interpolating) {
      c.drawImageRect(
        old,
        dst.shift(offset / step.toDouble()),
        dst,
        ui.Paint()
          ..blendMode = ui.BlendMode.src
          ..filterQuality = ui.FilterQuality.none
          ..isAntiAlias = false,
      );
    } else if (mode == HyperBlurPanMode.linear) {
      c.save();
      c.clipRect(dst, doAntiAlias: false);
      c.drawImage(
        old,
        ui.Offset(-_x / 8, -_y / 8),
        ui.Paint()
          ..filterQuality = ui.FilterQuality.low
          ..blendMode = ui.BlendMode.src,
      );
      c.restore();
    } else {
      _drawMidpoint(c, dst);
    }
    _edges(c, bounds, dst, shader);
  }

  void _drawMidpoint(ui.Canvas c, ui.Rect dst) {
    final old = _anchor!;
    final dx = _x % 8, dy = _y % 8;
    final shader = _shader ??= HyperBlurShaders.panProgram!.fragmentShader();
    shader
      ..setFloat(0, old.width.toDouble())
      ..setFloat(1, old.height.toDouble())
      ..setFloat(2, ((_x - dx) ~/ 8).toDouble())
      ..setFloat(3, ((_y - dy) ~/ 8).toDouble())
      ..setFloat(4, dx != 0 ? 1 : 0)
      ..setFloat(5, dy != 0 ? 1 : 0)
      ..setFloat(6, (dx + dy) / 8)
      ..setImageSampler(0, old);
    c.drawRect(dst, ui.Paint()..shader = shader);
  }

  static void _edges(
    ui.Canvas c,
    ui.Rect bounds,
    ui.Rect dst,
    ui.Paint shader,
  ) {
    // Explicit rectangles avoid shading the interior and masking it later.
    c.drawRect(ui.Rect.fromLTRB(0, 0, bounds.right, dst.top), shader);
    c.drawRect(
      ui.Rect.fromLTRB(0, dst.bottom, bounds.right, bounds.bottom),
      shader,
    );
    c.drawRect(ui.Rect.fromLTRB(0, dst.top, dst.left, dst.bottom), shader);
    c.drawRect(
      ui.Rect.fromLTRB(dst.right, dst.top, bounds.right, dst.bottom),
      shader,
    );
  }

  void _commit(ui.Image image) {
    if (_bound != 0) return; // Never feed a displaced estimate back.
    _anchor?.dispose();
    _anchor = image.clone();
    _valid = ui.Offset.zero & _size;
    _x = _y = 0;
  }

  /// Invalidate the retained first pass and pending displacement.
  void reset() {
    _anchor?.dispose();
    _anchor = null;
    _valid = _reused = ui.Rect.zero;
    _bound = 0;
    _x = _y = 0;
  }

  /// Release all retained images and shaders.
  void dispose() {
    reset();
    _shader?.dispose();
    _shader = null;
    _pipeline.dispose();
  }
}
