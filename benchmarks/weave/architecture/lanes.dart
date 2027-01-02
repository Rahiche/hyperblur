part of '../main.dart';

const laneMethods = ['solo', 'lanes'];
late final ui.FragmentShader lanes;
final expand = ui.ImageFilter.matrix(
  Float64List.fromList([32, 0, 0, 0, 0, 32, 0, 0, 0, 0, 1, 0, -80, -80, 0, 1]),
  filterQuality: ui.FilterQuality.low,
);
void drawLanes(Canvas c, ui.Image src, String method) {
  if (sigma != 64 ||
      src.width % 32 != 0 ||
      src.height % 16 != 0 ||
      !Platform.isMacOS ||
      !ui.ImageFilter.isShaderFilterSupported) {
    throw UnsupportedError(
      'Need 32x16-aligned input on macOS Impeller and sigma 64',
    );
  }
  lanes
    ..setFloat(0, src.width.toDouble())
    ..setFloat(1, src.height.toDouble())
    ..setFloat(2, laneMethods.indexOf(method).toDouble())
    ..setImageSampler(0, src, filterQuality: FilterQuality.medium);
  c.save();
  c.clipRect(area(src), doAntiAlias: false);
  c.drawRect(
    Rect.fromLTWH(
      0,
      0,
      (src.width / 32).ceilToDouble() + 5,
      (src.height / 32).ceilToDouble() + 5,
    ),
    Paint()
      ..shader = lanes
      ..imageFilter = expand,
  );
  c.restore();
}

// Lab only. In this Impeller version, replacing the first filter input
// texture preserves the sampler descriptor. Supply a linear descriptor
// and let the automatic input replace the 1x1 diagnostic texture.
late final ui.FragmentShader _area;
late final ui.ImageFilter _paired;
Future<void> preparePairs() async {
  Future<ui.FragmentShader> program(String suffix) async =>
      (await ui.FragmentProgram.fromAsset(
        'packages/hyperblur/shaders/hyperblur_weave_$suffix.frag',
      )).fragmentShader();
  _area = await program('area');
  final filter = await program('filter');
  final marker = raster(
    1,
    1,
    (c) => c.drawColor(const Color(0xffff00ff), BlendMode.src),
  );
  filter.setImageSampler(0, marker, filterQuality: FilterQuality.low);
  marker.dispose();
  // A tiny positive origin selects the paired branch of the existing
  // shader, keeping it within 1/10,000 of one coarse texel at the corner.
  const params = [
    .93508527,
    2.81358792,
    4.71321341,
    .34996494,
    .13158214,
    .01845292,
    .0001,
  ];
  for (int i = 0; i < params.length; i++) {
    filter.setFloat(2 + i, params[i]);
  }
  _paired = ui.ImageFilter.compose(
    inner: ui.ImageFilter.shader(filter),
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
      filterQuality: FilterQuality.low,
    ),
  );
}

void drawPairs(Canvas c, ui.Image src) {
  if (!Platform.isMacOS || sigma != 64) {
    throw UnsupportedError('Tested on macOS at sigma 64');
  }
  final dims = src.width | src.height;
  _area
    ..setFloat(0, src.width.toDouble())
    ..setFloat(1, src.height.toDouble())
    ..setFloat(
      2,
      dims % 16 == 0
          ? 4
          : dims % 8 == 0
          ? 3
          : 0,
    )
    ..setImageSampler(0, src, filterQuality: FilterQuality.low)
    ..setImageSampler(1, src, filterQuality: FilterQuality.medium);
  c.save();
  c.clipRect(area(src), doAntiAlias: false);
  c.drawRect(
    Rect.fromLTWH(
      0,
      0,
      (src.width / 32).ceilToDouble() + 12,
      (src.height / 32).ceilToDouble() + 12,
    ),
    Paint()
      ..shader = _area
      ..imageFilter = _paired,
  );
  c.restore();
}
