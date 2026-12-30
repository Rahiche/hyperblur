part of 'hyperblur_atlas.dart';

/// Work performed on the last successful update.
enum HyperBlurUpdate {
  /// Rebuild from the entire source.
  full,

  /// Recompute the changed tiles and refilter the small grid.
  patch,

  /// Keep the anchor. The union of outstanding changes stays pending.
  reuse,
}

/// Retains a full-coverage, dense box atlas across local background edits.
///
/// Supply a conservative rectangle of all changed physical source pixels,
/// including erased content. Omit it for unknown changes. Use one instance
/// per independent sequence. Moving foreground glass does not count as damage.
///
/// [tolerance] is opt-in. The bound is relative to a fresh dense atlas in
/// real arithmetic, before GPU rounding, color conversion and composition.
/// It is not a guarantee about visibility, display bytes or a Gaussian target.
/// Call [dispose] when finished. Each returned atlas is independently owned.
class HyperBlurAtlasCache {
  /// Select a fitted continuous bank. With [incremental] off (the default)
  /// each refresh rebuilds the atlas. Enabling it adds a grid copy, which
  /// slowed some devices and can change rounding near the updated tiles.
  HyperBlurAtlasCache({
    int levels = 5,
    this.tolerance = 0,
    this.incremental = false,
  }) : _pipeline = HyperBlurAtlasPipeline.continuous(
         levels: levels,
         bilinearReduction: true,
       ) {
    if (!tolerance.isFinite || tolerance < 0 || tolerance > 255) {
      throw RangeError.range(tolerance, 0, 255, 'tolerance');
    }
  }

  /// Allowed extra change per premultiplied SDR channel in 0–255 units.
  final double tolerance;

  /// Whether to recompute only the dirty portion of the source grid.
  final bool incremental;
  final HyperBlurAtlasPipeline _pipeline;
  ui.Image? _grid;
  HyperBlurAtlas? _atlas;
  ui.Rect _pending = ui.Rect.zero;
  HyperBlurUpdate? _last;
  double _bound = 0;
  _Density? _density;

  /// Last successful update, or null after reset.
  HyperBlurUpdate? get lastUpdate => _last;

  /// Worst-case change still outstanding in the ideal dense atlas.
  double get pendingBound => _bound;

  /// Whether the last reduction used hardware bilinear sampling.
  bool get usedBilinearReduction => _pipeline.usedBilinearReduction;

  // A positive separable bank maps a rectangular change mask to an outer
  // product. Maximize over the stored coordinates of the SAME level.
  // A nonincreasing symmetric kernel peaks inside the occupied interval.
  static double _peak(int a, int b, int length, List<double> taps) {
    final cells = (length + 31) ~/ 32 + 4;
    final first = a == 0 ? 0 : 2 + a ~/ 32;
    final end = b == length ? cells : 2 + (b + 31) ~/ 32;
    if (end - first >= 25) return 1;
    final lo = a == 0 ? -64 : a;
    final hi = b == length ? (cells - 2) * 32 : b;
    double peak = 0;
    for (int j = first; j < end; j++) {
      double sum = 0;
      for (int i = -11; i <= 11; i++) {
        final left = ((j + i).clamp(0, cells - 1) - 2) * 32;
        final count = math.min(left + 32, hi) - math.max(left, lo);
        if (count > 0) sum += taps[i.abs()] * count;
      }
      peak = math.max(peak, sum);
    }
    return peak / 32;
  }

  /// Ideal worst-case influence of [damage] on this bank's stored grid.
  /// Rounds outward, clips to the image and includes replicated border pixels.
  double influence(ui.Rect damage, {required int width, required int height}) {
    if (width <= 0 || height <= 0 || !damage.isFinite) {
      throw ArgumentError('Expected finite damage and positive dimensions');
    }
    final rect = damage.intersect(
      ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    );
    if (rect.isEmpty) return 0;
    double bound = 0;
    for (final taps in _pipeline._taps) {
      final x = _peak(rect.left.floor(), rect.right.ceil(), width, taps);
      final y = _peak(rect.top.floor(), rect.bottom.ceil(), height, taps);
      bound = math.max(bound, 255 * x * y);
    }
    return bound;
  }

  static _Window _dirty(ui.Rect r, int w, int h) {
    int start(double p) => p.floor() == 0 ? 0 : 2 + p.floor() ~/ 32;
    int end(double p, int n) =>
        p.ceil() == n ? 4 + (n + 31) ~/ 32 : 2 + (p.ceil() + 31) ~/ 32;
    final x = start(r.left), y = start(r.top);
    return (
      bounds: r,
      x: x,
      y: y,
      width: end(r.right, w) - x,
      height: end(r.bottom, h) - y,
    );
  }

  static ui.Image _patch(ui.Image old, ui.Image patch, _Window window) {
    final recorder = ui.PictureRecorder();
    final paint = ui.Paint()
      ..blendMode = ui.BlendMode.src
      ..filterQuality = ui.FilterQuality.none;
    ui.Canvas(recorder)
      ..drawImage(old, ui.Offset.zero, paint)
      ..drawImage(
        patch,
        ui.Offset(window.x.toDouble(), window.y.toDouble()),
        paint,
      );
    return HyperBlurAtlasPipeline._finish(recorder, old.width, old.height);
  }

  HyperBlurAtlas _snapshot() {
    final a = _atlas!;
    return HyperBlurAtlas._(a.image.clone(), a.sigmas, a.sourceSize);
  }

  /// Like [update], but treats a collection of scattered edits separately.
  ///
  /// Every sliding 4×4 group of 32-pixel tiles gets a shared area budget.
  /// At tolerance 2, up to 128 damaged pixels per group can be skipped.
  /// Repeated edits to the same location are counted once. Inside each tile
  /// we count the enclosing rectangle, including any gaps. Replicated edges
  /// trigger a refresh. The proof is specific to the fitted phase-balanced
  /// bank and dense box reduction. See Section 7.17 in RESULTS.md.
  HyperBlurAtlas? updateRegions(ui.Image source, Iterable<ui.Rect> damage) {
    final size = ui.Size(source.width.toDouble(), source.height.toDouble());
    if (_atlas?.sourceSize != size) return update(source);
    final frame = ui.Offset.zero & size;
    final density = _density ??= _Density();
    if (!_pending.isEmpty && density.empty) {
      density.add(_pending, frame, tolerance);
    }
    var pending = _pending;
    for (final r in damage) {
      if (!r.isFinite) {
        reset();
        throw ArgumentError.value(r, 'damage', 'Expected finite bounds');
      }
      final change = r.intersect(frame);
      if (change.isEmpty) continue;
      pending = pending.isEmpty ? change : pending.expandToInclude(change);
      density.add(change, frame, tolerance);
    }
    if (density.bound <= tolerance) {
      _pending = pending;
      _bound = density.bound;
      _last = HyperBlurUpdate.reuse;
      return _snapshot();
    }
    return _refresh(source, size, pending);
  }

  /// Call after shader warm-up. Returns null when unavailable or disposed.
  /// [damage] is relative to the last call, even when it reused the result.
  /// An empty rectangle declares no changes. Null or a resize forces refresh.
  HyperBlurAtlas? update(ui.Image source, {ui.Rect? damage}) {
    if (_pipeline._disposed || HyperBlurShaders.atlasProgram == null) {
      return null;
    }
    if (damage != null && !damage.isFinite) {
      reset();
      throw ArgumentError.value(damage, 'damage', 'Expected finite bounds');
    }
    final w = source.width, h = source.height;
    final size = ui.Size(w.toDouble(), h.toDouble());
    final frame = ui.Offset.zero & size;
    if (_atlas?.sourceSize == size && damage != null) {
      final change = damage.intersect(frame);
      if (change.isEmpty) {
        _last = HyperBlurUpdate.reuse;
        return _snapshot();
      }
      _density = null;
      _pending = _pending.isEmpty ? change : _pending.expandToInclude(change);
      final bound = tolerance == 0
          ? 255.0
          : influence(_pending, width: w, height: h);
      if (bound <= tolerance) {
        _bound = bound;
        _last = HyperBlurUpdate.reuse;
        return _snapshot();
      }
      return _refresh(source, size, _pending);
    }
    return _refresh(source, size, null);
  }

  HyperBlurAtlas? _refresh(ui.Image source, ui.Size size, ui.Rect? pending) {
    final filter = HyperBlurShaders.atlasProgram;
    if (_pipeline._disposed || filter == null) return null;
    _Window? window;
    if (incremental && pending != null) {
      final area = _dirty(pending, source.width, source.height);
      if (area.width < _grid!.width || area.height < _grid!.height) {
        window = area;
      }
    }
    // Any failed refresh invalidates the previous anchor. A later damage
    // declaration may be relative to the failed frame.
    ui.Image? next;
    try {
      final part = _pipeline._reduce(source, window);
      if (part == null) {
        reset();
        return null;
      }
      if (window == null) {
        next = part;
      } else {
        try {
          next = _patch(_grid!, part, window);
        } finally {
          part.dispose();
        }
      }
      final atlas = _pipeline._filter(next.clone(), size, filter, null);
      reset();
      _atlas = atlas;
      _grid = next;
      _last = window == null ? HyperBlurUpdate.full : HyperBlurUpdate.patch;
    } catch (_) {
      next?.dispose();
      reset();
      rethrow;
    }
    return _snapshot();
  }

  /// Discard history without destroying shader instances.
  void reset() {
    _grid?.dispose();
    _atlas?.dispose();
    _grid = null;
    _atlas = null;
    _density = null;
    _pending = ui.Rect.zero;
    _bound = 0;
    _last = null;
  }

  /// Permanently release history and shaders.
  void dispose() {
    reset();
    _pipeline.dispose();
  }
}

// Every symmetric bank row factors as a uniform four-cell average followed
// by a nonnegative unit-mass filter. Bound all levels with one sliding sum.
// The key stride exceeds the maximum number of guarded columns plus 3.
class _Density {
  static const _stride = 16384;
  final _boxes = <int, ui.Rect>{};
  final _areas = <int, int>{};
  bool get empty => _boxes.isEmpty;
  double bound = 0;
  void add(ui.Rect r, ui.Rect frame, double tolerance) {
    if (bound > tolerance) return;
    final a = r.left.floor(),
        b = r.top.floor(),
        c = r.right.ceil(),
        d = r.bottom.ceil();
    if (a == 0 || b == 0 || c == frame.right || d == frame.bottom) {
      bound = double.infinity;
      return;
    }
    for (int y = b ~/ 32; y * 32 < d; y++) {
      for (int x = a ~/ 32; x * 32 < c; x++) {
        final key = y * _stride + x;
        final box = ui.Rect.fromLTRB(
          math.max(x * 32, a).toDouble(),
          math.max(y * 32, b).toDouble(),
          math.min(x * 32 + 32, c).toDouble(),
          math.min(y * 32 + 32, d).toDouble(),
        );
        final old = _boxes[key];
        final next = old?.expandToInclude(box) ?? box;
        if (next == old) continue;
        _boxes[key] = next;
        final change =
            (next.width * next.height -
                    (old == null ? 0 : old.width * old.height))
                .toInt();
        for (int j = 0; j < 4; j++) {
          for (int i = 0; i < 4; i++) {
            final window = key + j * _stride + i;
            final sum = (_areas[window] ?? 0) + change;
            _areas[window] = sum;
            bound = math.max(bound, 255 * sum / 16384);
            if (bound > tolerance) return;
          }
        }
      }
    }
  }
}
