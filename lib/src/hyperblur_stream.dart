part of 'hyperblur_atlas.dart';

/// A cached horizontal reduction of an immutable, full-width feed item.
/// Replace the profile whenever the item changes. Dispose when evicted.
class HyperBlurProfile {
  HyperBlurProfile._(this._rows, this.width, this.height);
  final ui.Image _rows;
  final int width, height;
  bool _disposed = false;

  void dispose() {
    if (!_disposed) _rows.dispose();
    _disposed = true;
  }
}

/// Experimental guarded grids for changing sources. The caller owns all
/// returned handles. Apply [HyperBlurAtlasPipeline.filterReduced] to the
/// grid using the dimensions of the visible, full-resolution source.
class HyperBlurStream {
  HyperBlurStream._(this._rows, this._columns, this._mirror, this._piece);
  final ui.FragmentShader _rows, _columns, _mirror;
  final ui.FragmentProgram _piece;
  final _strips = <ui.FragmentShader>[];
  bool _disposed = false;

  /// Returns null on Flutter versions without filtered sampler binding.
  /// In that case use [HyperBlurAtlasPipeline.processImage] on a full frame.
  static Future<HyperBlurStream?> create() async {
    final programs = await HyperBlurShaders.loadStream();
    final rows = programs.first.fragmentShader();
    final Function bind = rows.setImageSampler;
    if (bind is! _FilteredSampler) {
      rows.dispose();
      return null;
    }
    return HyperBlurStream._(
      rows,
      programs.first.fragmentShader(),
      programs[1].fragmentShader(),
      programs.last,
    );
  }

  static int _cells(int pixels) => (pixels + 31) ~/ 32 + 4;

  ui.Image _run(
    ui.FragmentShader shader,
    ui.Image source,
    int w,
    int h,
    List<double> params,
  ) {
    if (_disposed) throw StateError('Disposed stream');
    for (int i = 0; i < params.length; i++) {
      shader.setFloat(i, params[i]);
    }
    final Function bind = shader.setImageSampler;
    (bind as _FilteredSampler)(0, source, filterQuality: ui.FilterQuality.low);
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..shader = shader,
    );
    return HyperBlurAtlasPipeline._finish(recorder, w, h);
  }

  /// Reduces this frame alone, with 32 symmetric bilinear samples per cell.
  /// Crop coordinates are integer source pixels. Fine textures can alias.
  ui.Image mirror(
    ui.Image source, {
    int x = 0,
    int y = 0,
    int? width,
    int? height,
  }) {
    final w = width ?? source.width - x, h = height ?? source.height - y;
    if (x < 0 ||
        y < 0 ||
        w <= 0 ||
        h <= 0 ||
        x + w > source.width ||
        y + h > source.height) {
      throw ArgumentError('Invalid source crop');
    }
    return _run(_mirror, source, _cells(w), _cells(h), [
      source.width.toDouble(),
      source.height.toDouble(),
      w.toDouble(),
      h.toDouble(),
      x.toDouble(),
      y.toDouble(),
    ]);
  }

  /// Reduce an uncached stack in one narrow render pass and a vertical sum.
  /// Each source is full width, opaque and drawn at native pixel scale.
  /// Set [dense] to false to reproduce the mirror pattern even across
  /// item seams. No item identity or motion information is required.
  ui.Image strips(
    List<ui.Image> items, {
    int skip = 0,
    required int height,
    bool dense = true,
  }) {
    if (_disposed) throw StateError('Disposed stream');
    if (items.isEmpty ||
        height < 1 ||
        skip < 0 ||
        skip >= items.first.height ||
        items.any((i) => i.width != items.first.width) ||
        items.fold<int>(-skip, (n, i) => n + i.height) < height) {
      throw ArgumentError('Invalid image stack or viewport');
    }
    final width = items.first.width;
    final columns = _cells(width), lines = _cells(height) * 32;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    int y = -skip, used = 0;
    for (int i = 0; i < items.length && y < height; i++) {
      used++;
      final source = items[i];
      if (_strips.length == i) _strips.add(_piece.fragmentShader());
      final shader = _strips[i]
        ..setFloat(0, width.toDouble())
        ..setFloat(1, source.height.toDouble())
        ..setFloat(2, y.toDouble())
        ..setFloat(3, height.toDouble())
        ..setFloat(4, dense ? 1 : 0);
      final Function bind = shader.setImageSampler;
      (bind as _FilteredSampler)(
        0,
        source,
        filterQuality: ui.FilterQuality.low,
      );
      final lo = i == 0 ? 0 : y + 64;
      y += source.height;
      final hi = y >= height ? lines : y + 64;
      canvas.drawRect(
        ui.Rect.fromLTRB(0, lo.toDouble(), columns.toDouble(), hi.toDouble()),
        ui.Paint()
          ..isAntiAlias = false
          ..shader = shader,
      );
    }
    // A smaller stack must not pin images from previous frames.
    while (_strips.length > used) {
      _strips.removeLast().dispose();
    }
    final rows = HyperBlurAtlasPipeline._finish(recorder, columns, lines);
    try {
      return _run(_columns, rows, columns, _cells(height), [
        columns.toDouble(),
        lines.toDouble(),
        2,
      ]);
    } finally {
      rows.dispose();
    }
  }

  /// Processes every pixel. Keep this profile while reusing the same image.
  HyperBlurProfile profile(ui.Image source) {
    final w = source.width, h = source.height;
    return HyperBlurProfile._(
      _run(_rows, source, _cells(w), h, [w.toDouble(), h.toDouble(), 0]),
      w,
      h,
    );
  }

  /// Stack consecutive profiles in display order, cropping [skip] rows off
  /// the first. Requires an opaque edge-to-edge stack at native pixel scale.
  /// The vertical guards clamp to the first and last *visible* rows.
  ui.Image stack(
    List<HyperBlurProfile> items, {
    int skip = 0,
    required int height,
  }) {
    if (_disposed) throw StateError('Disposed stream');
    if (items.isEmpty || skip < 0 || skip >= items.first.height || height < 1) {
      throw ArgumentError('Invalid viewport');
    }
    final w = items.first.width, columns = _cells(w);
    int total = -skip;
    for (final p in items) {
      if (p._disposed) throw StateError('Disposed profile');
      if (p.width != w) throw ArgumentError('Inconsistent widths');
      total += p.height;
    }
    if (total < height) throw ArgumentError('Viewport extends beyond stack');
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final paint = ui.Paint()..filterQuality = ui.FilterQuality.none;
    int y = -skip;
    for (final p in items) {
      canvas.drawImage(p._rows, ui.Offset(0, y.toDouble()), paint);
      y += p.height;
      if (y >= height) break;
    }
    final rows = HyperBlurAtlasPipeline._finish(recorder, columns, height);
    try {
      return _run(_columns, rows, columns, _cells(height), [
        columns.toDouble(),
        height.toDouble(),
        1,
      ]);
    } finally {
      rows.dispose();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final s in [_rows, _columns, _mirror, ..._strips]) {
      s.dispose();
    }
  }
}
