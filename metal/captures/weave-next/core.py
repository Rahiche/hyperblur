from pathlib import Path
s=Path('build/weave-next/core.dart').read_text().replace('for known, low-detail SDR backgrounds','for SDR backgrounds').replace("import 'dart:ui'", "import 'dart:typed_data';\nimport 'dart:ui'")
i=s.index('/// A sparse')
j=s.index('/// Call [load]')
s=s[:i]+'''/// Source coverage for each 32×32 tile.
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
''' + s[j:]
s=s.replace('this.combined) {','this.combined, this.sampling) {')
s=s.replace('  final bool combined;', '''  final bool combined;

  /// How each tile is averaged before applying the residual blur.
  final WeaveSampling sampling;
  ui.ImageFilter? _direct;

  /// Full-coverage live path. [sigma] is in source pixels.
  ///
  /// Draw the current frame with [drawLive]. No previous frame is read.
  /// Set [useMipmaps] to false for sources with unknown mipmap contents
  /// or to eliminate bias from repeated 8-bit mipmap rounding.
  static Future<HyperBlurWeave> live({
    double sigma = 64, bool useMipmaps = true,
  }) => load(sigma: sigma, combine: true,
             sampling: useMipmaps ? WeaveSampling.mipmap : WeaveSampling.area);
''')
s=s.replace('    bool combine = false,','    bool combine = false,\n    WeaveSampling sampling = WeaveSampling.sparse,')
s=s.replace("[program(''), program('_filter')]", "[program(sampling == WeaveSampling.sparse ? '' : '_area'), program('_filter')]")
s=s.replace('combine && ui.ImageFilter.isShaderFilterSupported,', 'combine && ui.ImageFilter.isShaderFilterSupported, sampling,')
i=s.index('  /// Produces a reusable field.')
j=s.index('    // Extend the checker',i)
s=s[:i]+'''  void _configure(ui.Image source) {
    if (_disposed) throw StateError('Weave has been disposed');
    _reduce
      ..setFloat(0, source.width.toDouble())
      ..setFloat(1, source.height.toDouble());
    if (sampling == WeaveSampling.sparse) return;
    // Only descend through exact halvings in both dimensions. Otherwise
    // a phase-dependent resample can turn a one-pixel line on and off.
    final dims = source.width | source.height;
    final level = sampling == WeaveSampling.area ? 0 :
                  dims % 16 == 0 ? 4 : dims % 8 == 0 ? 3 : 0;
    _reduce.setFloat(2,level.toDouble());
    final Function bind = _reduce.setImageSampler;
    (bind as _LinearSampler)(1,source,filterQuality:ui.FilterQuality.medium);
  }

  /// Draw the blurred source at (0,0) in source pixel coordinates.
  ///
  /// On Impeller at 1:1 scale the paint reduces, filters and expands the
  /// image without a separate Dart snapshot. Use [processImage] to cache
  /// a field or draw it to multiple destinations.
  void drawLive(ui.Canvas canvas, ui.Image source) {
    if (_disposed) throw StateError('Weave has been disposed');
    final rect=ui.Rect.fromLTWH(0,0,source.width.toDouble(),source.height.toDouble());
    final matrix=canvas.getTransform();
    if(!combined || !_identity(matrix) || !canvas.getLocalClipBounds().contains(rect.topLeft) ||
       canvas.getLocalClipBounds().intersect(rect)!=rect) {
      final field=processImage(source);
      try {
        field.draw(canvas,rect);
      } finally {
        field.dispose();
      }
      return;
    }
    _configure(source);
    final Function bind = _reduce.setImageSampler;
    (bind as _LinearSampler)(0,source,filterQuality:ui.FilterQuality.low);
    // Texel center 6.5 is the knot at source coordinate zero.
    _direct??=ui.ImageFilter.compose(
      inner:_residual!,
      outer:ui.ImageFilter.matrix(Float64List.fromList([
        32,0,0,0, 0,32,0,0, 0,0,1,0, -208,-208,0,1
      ]),filterQuality:ui.FilterQuality.low));
    final w=(source.width+31)~/32+12, h=(source.height+31)~/32+12;
    canvas.save();
    canvas.clipRect(rect,doAntiAlias:false);
    canvas.drawRect(ui.Rect.fromLTWH(0,0,w.toDouble(),h.toDouble()),
      ui.Paint()..shader=_reduce..imageFilter=_direct);
    canvas.restore();
  }

  static bool _identity(Float64List m) {
    for(int i=0;i<16;i++){
      if(m[i]!=(i%5==0?1:0))return false;
    }
    return true;
  }

  /// Produces a reusable field. The caller owns both source and result.
  HyperBlurWeaveField processImage(ui.Image source) {
    _configure(source);
    final w = (source.width + 31) ~/ 32, h = (source.height + 31) ~/ 32;
''' + s[j:]
s=s.replace(' || !canvas.getLocalClipBounds().contains(rect.topLeft) ||',' ||')
Path('lib/weave.dart').write_text(s)
