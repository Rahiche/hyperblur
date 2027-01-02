import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:hyperblur_metal/hyperblur_metal.dart';

const tokyo = 'assets/tokyo_neon.jpg', alpine = 'assets/alpine_golden.jpg';

Future<ui.Image> photo(int width, String asset, {Uint8List? bytes}) async {
  final height = width * 9 ~/ 16;
  final data = bytes ?? Uint8List.sublistView(await rootBundle.load(asset));
  final codec = await ui.instantiateImageCodec(
    data,
    targetWidth: width,
    allowUpscaling: false,
  );
  try {
    final input = (await codec.getNextFrame()).image;
    try {
      final aspect = width / height;
      final w = math.min(input.width.toDouble(), input.height * aspect);
      final h = w / aspect;
      final rec = ui.PictureRecorder();
      final canvas = ui.Canvas(rec);
      canvas.drawImageRect(
        input,
        ui.Rect.fromLTWH((input.width - w) / 2, (input.height - h) / 2, w, h),
        ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        ui.Paint()..filterQuality = ui.FilterQuality.medium,
      );
      final picture = rec.endRecording();
      try {
        return await picture.toImage(width, height);
      } finally {
        picture.dispose();
      }
    } finally {
      input.dispose();
    }
  } finally {
    codec.dispose();
  }
}

double percentile(List<double> values, double f) {
  final sorted = values.toList()..sort();
  if (f == 0.5) {
    return (sorted[(sorted.length - 1) ~/ 2] + sorted[sorted.length ~/ 2]) / 2;
  }
  return sorted[(sorted.length * f).ceil() - 1];
}

class Sample {
  const Sample(this.method, this.frame, this.position, this.gpu, this.elapsed);
  final MetalBlurMethod method;
  final int frame, position;
  final double gpu, elapsed;
}

Future<List<Sample>> measure(
  HyperBlurMetalController controller,
  double strength, {
  int frames = 60,
  int seed = 217,
}) async {
  final rng = math.Random(seed);
  final methods = MetalBlurMethod.values.toList();
  final positions = [0, 1, 2];
  final samples = <Sample>[];
  for (int i = 0; i < frames + 12; i++) {
    if (i % 3 == 0) {
      methods.shuffle(rng);
      positions.shuffle(rng);
    }
    final offset = ui.Offset(
      math.sin(i * 0.045) * controller.width * 0.035,
      math.cos(i * 0.055) * controller.height * 0.03,
    );
    for (int p = 0; p < 3; p++) {
      final method = methods[(p + positions[i % 3]) % 3];
      final clock = Stopwatch()..start();
      final gpu = await controller.render(
        strength: strength,
        method: method,
        offset: offset,
      );
      clock.stop();
      if (!gpu.isFinite || gpu <= 0) throw StateError('Invalid GPU time');
      if (i >= 12) {
        samples.add(
          Sample(method, i - 12, p, gpu, clock.elapsedMicroseconds / 1000),
        );
      }
    }
  }
  return samples;
}

ui.Image _pattern(int w, int h, {int? period, int phase = 0}) {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec)
    ..drawColor(const ui.Color(0xff000000), ui.BlendMode.src);
  final white = ui.Paint()
    ..color = const ui.Color(0xffffffff)
    ..isAntiAlias = false;
  if (period == null) {
    c.drawRect(
      ui.Rect.fromLTWH((w ~/ 2).toDouble(), 0, w.toDouble(), h.toDouble()),
      white,
    );
  } else {
    for (int x = -phase; x < w; x += period) {
      c.drawRect(
        ui.Rect.fromLTWH(
          x.toDouble(),
          0,
          (period ~/ 2).toDouble(),
          h.toDouble(),
        ),
        white,
      );
    }
  }
  final picture = rec.endRecording();
  try {
    return picture.toImageSync(w, h);
  } finally {
    picture.dispose();
  }
}

double _width(Uint8List bytes, int w, int h) {
  final start = (h ~/ 2) * w * 4;
  double at(double v) {
    for (int x = 1; x < w; x++) {
      final a = bytes[start + 4 * x - 4], b = bytes[start + 4 * x];
      if (a < v && b >= v) return x + (v - a) / (b - a);
    }
    throw StateError('Missing edge in output ($w × $h)');
  }

  return at(229.5) - at(25.5);
}

ui.Image _paint(ui.Image input, double strength, HyperBlurPainter? painter) {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  if (painter != null) {
    painter.draw(
      c,
      input,
      ui.Rect.fromLTWH(0, 0, input.width.toDouble(), input.height.toDouble()),
      strength: strength,
    );
  } else {
    c.drawImage(
      input,
      ui.Offset.zero,
      ui.Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: strength,
          sigmaY: strength,
          tileMode: ui.TileMode.clamp,
        ),
    );
  }
  final picture = rec.endRecording();
  try {
    return picture.toImageSync(input.width, input.height);
  } finally {
    picture.dispose();
  }
}

Future<Uint8List> _rgba(ui.Image output) async {
  try {
    return Uint8List.sublistView((await output.toByteData())!);
  } finally {
    output.dispose();
  }
}

Future<void> _check(HyperBlurPainter painter) async {
  const w = 1025, h = 513;
  final edge = _pattern(w, h);
  final native = await HyperBlurMetalController.fromImage(edge);
  try {
    for (final strength in [16.0, 32.0, 64.0]) {
      final widths = <String, double>{};
      for (final method in MetalBlurMethod.values) {
        await native.render(strength: strength, method: method);
        widths[method.name] = _width(await native.readRgba(), w, h);
      }
      widths['shader'] = _width(
        await _rgba(_paint(edge, strength, painter)),
        w,
        h,
      );
      final initial = _width(await _rgba(_paint(edge, strength, null)), w, h);
      stdout.writeln(
        'EDGE ${jsonEncode({'strength': strength, 'widths': widths, 'flutterAtSameSigma': initial})}',
      );
      if (widths.values.any(
        (x) => (x / (2.563103 * strength) - 1).abs() > 0.04,
      )) {
        throw StateError('Edge width mismatch $widths');
      }
      await native.render(strength: strength, offset: const ui.Offset(24, 0));
      final shifted = await native.readRgba();
      if (shifted[(h ~/ 2 * w + w ~/ 2) * 4] < 155) {
        throw StateError('Stale output');
      }
    }
  } finally {
    await native.dispose();
    edge.dispose();
  }
  // Detect swapped color channels, wrong premultiplication, clipping
  // to black at the border and missed rows on odd-sized surfaces.
  final solid = ui.PictureRecorder();
  ui.Canvas(solid).drawColor(const ui.Color(0x80e08020), ui.BlendMode.src);
  final picture = solid.endRecording();
  final image = picture.toImageSync(137, 71);
  picture.dispose();
  final source = await _rgba(image.clone());
  final texture = await HyperBlurMetalController.fromImage(image);
  try {
    for (final strength in [12.0, 80.0]) {
      await texture.render(strength: strength);
      for (final bytes in [
        await texture.readRgba(),
        await _rgba(_paint(image, strength, painter)),
      ]) {
        if (bytes.length != source.length) {
          throw StateError('Invalid output size');
        }
        for (int i = 0; i < bytes.length; i++) {
          if ((bytes[i] - source[i]).abs() > 2) {
            throw StateError(
              'Color or edge mismatch at $i: ${bytes[i]} vs ${source[i]}',
            );
          }
        }
      }
    }
    stdout.writeln('COLOR 137x71 premultiplied edges passed');
  } finally {
    await texture.dispose();
    image.dispose();
  }
  for (final period in [4, 7, 8, 15]) {
    int low = 255, high = 0;
    for (int phase = 0; phase < period; phase++) {
      final signal = _pattern(w, h, period: period, phase: phase);
      final px = await _rgba(_paint(signal, 16, painter));
      signal.dispose();
      for (int i = 128; i < w - 128; i++) {
        final value = px[(h ~/ 2 * w + i) * 4];
        low = math.min(low, value);
        high = math.max(high, value);
      }
    }
    stdout.writeln('GRATING $period $low $high');
    if (high - low > 3 || (high - 255 * (period ~/ 2) / period).abs() > 3) {
      throw StateError('Aliasing in shader');
    }
  }
}

// The 1x1 read depends on the full output image. This measures wall time
// through a CPU fence. Keep it separate from the native texture timings.
Future<void> _canvasTiming(
  int width,
  double strength,
  HyperBlurPainter painter,
  List<ui.Image> photos,
  int seed,
) async {
  final height = width * 9 ~/ 16;
  final edge = _pattern(width, height);
  double engine = strength, spread = 0;
  final target = _width(
    await _rgba(_paint(edge, strength, painter)),
    width,
    height,
  );
  try {
    for (int i = 0; i < 6; i++) {
      spread = _width(await _rgba(_paint(edge, engine, null)), width, height);
      if ((spread / target - 1).abs() < 0.015 || i == 5) break;
      engine *= target / spread;
    }
  } finally {
    edge.dispose();
  }
  stdout.writeln('MATCH $width $strength $target $engine $spread');
  if ((spread / target - 1).abs() > 0.035) {
    throw StateError('Cannot match Flutter blur strength');
  }
  final rng = math.Random(seed);
  bool flip = false;
  for (int i = 0; i < 48; i++) {
    if (i.isEven) {
      flip = rng.nextBool();
    } else {
      flip = !flip;
    }
    for (final shader in [flip, !flip]) {
      final clock = Stopwatch()..start();
      final image = _paint(
        photos[i % photos.length],
        shader ? strength : engine,
        shader ? painter : null,
      );
      final rec = ui.PictureRecorder();
      ui.Canvas(rec)
          .drawImage(image, ui.Offset(-width / 2, -height / 2), ui.Paint());
      final pic = rec.endRecording();
      final output = pic.toImageSync(1, 1);
      pic.dispose();
      image.dispose();
      final pixel = await _rgba(output);
      clock.stop();
      if (pixel[3] != 255) throw StateError('Empty Flutter output');
      if (i >= 8) {
        stdout.writeln(
          'CANVAS $width $strength ${i - 8} ${shader ? "shader" : "engine"} ${clock.elapsedMicroseconds}',
        );
      }
    }
  }
}

Future<void> runStudy(int seed) async {
  final painter = await HyperBlurPainter.load();
  try {
    await _check(painter);
    for (final width in [1920, 3840]) {
      final images = [await photo(width, tokyo), await photo(width, alpine)];
      final startup = Stopwatch()..start();
      final controller = await HyperBlurMetalController.fromImage(images.first);
      startup.stop();
      stdout.writeln('UPLOAD $width ${startup.elapsedMicroseconds}');
      stdout.writeln('DEVICE ${controller.device}');
      try {
        for (final strength in [16.0, 32.0, 64.0]) {
          final values = await measure(controller, strength, seed: seed);
          for (final s in values) {
            stdout.writeln(
              'FRAME $width $strength ${s.frame} ${s.position} ${s.method.name} ${s.gpu} ${s.elapsed}',
            );
          }
          await _canvasTiming(width, strength, painter, images, seed);
        }
      } finally {
        await controller.dispose();
        for (final image in images) {
          image.dispose();
        }
      }
    }
  } finally {
    painter.dispose();
  }
  stdout.writeln('FINISHED');
}

/// Produce an unscaled wipe from the actual texture and shader pixels. Keep
/// explicit texture readback completely separate from the timing runs.
Future<void> exportPreview() async {
  const width = 1920, height = 1080;
  final source = await photo(width, tokyo);
  final native = await HyperBlurMetalController.fromImage(source);
  final painter = await HyperBlurPainter.load();
  final bytes = await native.readRgba();
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final desc = ui.ImageDescriptor.raw(
    buffer,
    width: width,
    height: height,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  final codec = await desc.instantiateCodec();
  final metal = (await codec.getNextFrame()).image;
  final shader = _paint(source, 32, painter);
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  canvas.drawColor(const ui.Color(0xff10121a), ui.BlendMode.src);
  for (int i = 0; i < 3; i++) {
    final x = i * width / 3;
    canvas.save();
    canvas.clipRect(ui.Rect.fromLTWH(x, 0, width / 3, height.toDouble()));
    canvas.drawImage([source, metal, shader][i], ui.Offset.zero, ui.Paint());
    canvas.restore();
    if (i > 0) {
      canvas.drawRect(
        ui.Rect.fromLTWH(x - 1, 0, 2, height.toDouble()),
        ui.Paint()..color = const ui.Color(0xfffafafa),
      );
    }
    final text =
        ui.ParagraphBuilder(
            ui.ParagraphStyle(fontWeight: ui.FontWeight.w600, fontSize: 27),
          )
          ..pushStyle(
            ui.TextStyle(
              color: ui.Color([0xffeeeeee, 0xff71edd0, 0xffb6a4ff][i]),
            ),
          )
          ..addText(
            [
              'Original',
              'Metal texture   ·   32 px',
              'Flutter shader   ·   32 px',
            ][i],
          );
    final label = text.build()
      ..layout(const ui.ParagraphConstraints(width: 600));
    canvas.drawParagraph(label, ui.Offset(x + 28, height + 21));
    label.dispose();
  }
  final pic = rec.endRecording();
  final result = await pic.toImage(width, height + 76);
  final data = await result.toByteData(format: ui.ImageByteFormat.png);
  stdout.add(Uint8List.sublistView(data!));
  await stdout.flush();
  result.dispose();
  pic.dispose();
  shader.dispose();
  metal.dispose();
  codec.dispose();
  desc.dispose();
  buffer.dispose();
  painter.dispose();
  await native.dispose();
  source.dispose();
}
