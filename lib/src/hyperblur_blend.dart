part of 'hyperblur_atlas.dart';

/// Experimental wide blur of a spatial transition between two fixed,
/// opaque, equal-size SDR images. The display stays at source resolution.
///
/// [prepare] computes a reusable summary. Each subsequent [update] needs just
/// the new mask and five RGB values per guarded 32×32 cell. The mask is
/// opaque with blend amount in red (zero selects the first image). Vertices
/// are located at (32*i,32*j) in source pixels including the far boundary.
/// The crossfade operates in encoded color space.
class HyperBlurBlend {
  HyperBlurBlend._(
    this._a,
    this._b,
    this._stats,
    this._project,
    this._display,
    this._pipeline,
  );

  final ui.Image _a, _b, _stats;
  final ui.FragmentShader _project, _display;
  final HyperBlurAtlasPipeline _pipeline;
  bool _disposed = false;

  /// Number of opacity vertices across the input.
  int get maskWidth => (_a.width + 31) ~/ 32 + 1;

  /// Number of opacity vertices down the input.
  int get maskHeight => (_a.height + 31) ~/ 32 + 1;

  /// Retains clones of both layers until [dispose]. The caller keeps
  /// ownership of the inputs. Shader loading and setup are one-time costs.
  /// GPU work may be deferred until the first use.
  static Future<HyperBlurBlend> prepare(
    ui.Image a,
    ui.Image b, {
    int levels = 5,
  }) async {
    final w = a.width, h = a.height;
    if (w != b.width || h != b.height || w > 8192 || h > 8192) {
      throw ArgumentError('Expected two equal-size layers up to 8192×8192');
    }
    final pipeline = HyperBlurAtlasPipeline.continuous(
      levels: levels,
      dense: true,
    );
    final first = a.clone(), second = b.clone();
    ui.Image? rows, stats;
    ui.FragmentShader? setup, project, display;
    try {
      if (await HyperBlurShaders.loadAtlas() == null) {
        throw StateError('Missing atlas program');
      }
      final programs = await HyperBlurShaders.loadBlend();
      final x = (w + 31) ~/ 32 + 4, y = (h + 31) ~/ 32 + 4;
      setup = programs[0].fragmentShader()
        ..setFloat(0, w.toDouble())
        ..setFloat(1, h.toDouble())
        ..setFloat(2, 0)
        ..setImageSampler(0, first)
        ..setImageSampler(1, second);
      rows = _run(setup, 3 * x, h);
      setup
        ..setFloat(2, 1)
        ..setImageSampler(0, rows)
        ..setImageSampler(1, rows);
      stats = _run(setup, 5 * x, y);
      project = programs[1].fragmentShader()
        ..setFloat(0, w.toDouble())
        ..setFloat(1, h.toDouble())
        ..setImageSampler(0, stats);
      display = programs[2].fragmentShader()
        ..setFloat(0, w.toDouble())
        ..setFloat(1, h.toDouble())
        ..setImageSampler(0, first)
        ..setImageSampler(1, second);
      return HyperBlurBlend._(first, second, stats, project, display, pipeline);
    } catch (_) {
      first.dispose();
      second.dispose();
      pipeline.dispose();
      project?.dispose();
      display?.dispose();
      stats?.dispose();
      rethrow;
    } finally {
      setup?.dispose();
      rows?.dispose();
    }
  }

  static ui.Image _run(ui.FragmentShader shader, int w, int h) {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..shader = shader,
    );
    return HyperBlurAtlasPipeline._finish(recorder, w, h);
  }

  void _check(ui.Image mask) {
    if (_disposed) throw StateError('Blend disposed');
    if (mask.width != maskWidth || mask.height != maskHeight) {
      throw ArgumentError('Expected a $maskWidth × $maskHeight vertex mask');
    }
  }

  /// Draw the matching full-resolution transition in source coordinates.
  /// Apply the same canvas transform to this and the atlas destination.
  void drawBackground(ui.Canvas canvas, ui.Image mask) {
    _check(mask);
    final Function bind = _display.setImageSampler;
    if (bind is _FilteredSampler) {
      bind(2, mask, filterQuality: ui.FilterQuality.low);
      _display.setFloat(2, 1);
    } else {
      _display
        ..setFloat(2, 0)
        ..setImageSampler(2, mask);
    }
    canvas.drawRect(
      ui.Rect.fromLTWH(0, 0, _a.width.toDouble(), _a.height.toDouble()),
      ui.Paint()..shader = _display,
    );
  }

  /// Caller-owned guarded grid for inspection or custom filters.
  ui.Image reduce(ui.Image mask) {
    _check(mask);
    _project.setImageSampler(1, mask);
    return _run(_project, maskWidth + 3, maskHeight + 3);
  }

  /// Returns a caller-owned set of blur strengths for this mask.
  HyperBlurAtlas update(ui.Image mask) => _pipeline._filter(
    reduce(mask),
    ui.Size(_a.width.toDouble(), _a.height.toDouble()),
    HyperBlurShaders.atlasProgram!,
    null,
  );

  /// Release layer clones, shader handles and precomputed statistics.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _project.dispose();
    _display.dispose();
    _pipeline.dispose();
    _a.dispose();
    _b.dispose();
    _stats.dispose();
  }
}
