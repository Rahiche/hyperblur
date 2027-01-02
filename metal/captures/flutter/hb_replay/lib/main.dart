// Run the same post-decode workload as the native apps. Fixture creation is
// macOS-only and exports the live app's full-size procedural image and mask.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:hyperblur/hyperblur.dart';
import 'live.dart' as live;

const channel = MethodChannel('org.hyperblur.replay');
const fitted = bool.fromEnvironment('HB_FITTED');
const scenes = ['edge', 'orbit', 'tide', 'drift'];

Future<void> generate(Directory out) async {
  final program = await ui.FragmentProgram.fromAsset('scenes.frag');
  final shader = program.fragmentShader();
  const t = 2.5;
  for (final w in [1920, 3840]) {
    final h = w * 9 ~/ 16;
    final bounds = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
    for (final name in scenes) {
      final i = scenes.indexOf(name) - 1;
      for (final mask in [false, true]) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        final white = Paint()..color = const Color(0xffffffff);
        if (i < 0) {
          canvas.drawColor(const Color(0xff000000), BlendMode.src);
          canvas.drawRect(
            Rect.fromLTRB(mask ? 0 : w / 2, 0, bounds.right, bounds.bottom),
            white,
          );
        } else if (mask) {
          canvas.scale(w / 960, h / 540);
          canvas.drawPath(live.Liquid(live.orbs(i, t, null), t).path, white);
        } else {
          shader
            ..setFloat(0, bounds.width)
            ..setFloat(1, bounds.height)
            ..setFloat(2, t)
            ..setFloat(3, i.toDouble());
          canvas.drawRect(bounds, Paint()..shader = shader);
        }
        final pic = recorder.endRecording();
        final image = await pic.toImage(w, h);
        pic.dispose();
        final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        await File(
          '${out.path}/$w-$name${mask ? "-mask" : ""}.png',
        ).writeAsBytes(data.buffer.asUint8List());
        image.dispose();
      }
    }
  }
  shader.dispose();
}

Future<ui.Image> decode(String asset) async {
  final bytes = (await rootBundle.load(
    'fixtures/$asset.png',
  )).buffer.asUint8List();
  final codec = await ui.instantiateImageCodec(bytes);
  final img = (await codec.getNextFrame()).image;
  codec.dispose();
  return img;
}

final pipeline = HyperBlurPipeline();
final shader = HyperBlurShaders.reconstructProgram!.fragmentShader();
Future<ByteData> draw(
  ui.Image src,
  ui.Image mask,
  bool hyper,
  double radius,
) async {
  final w = src.width, h = src.height;
  final bounds = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
  final recorder = ui.PictureRecorder();
  final c = Canvas(recorder);
  c.drawImage(src, Offset.zero, Paint());
  c.saveLayer(bounds, Paint());
  HyperBlurCoarseField? field;
  if (hyper) {
    field = pipeline.processImage(
      src,
      sigma: 64,
      linearLight: false,
      preserveEdges: true,
      sampling: HyperBlurSampling.spectral,
      reconstruction: fitted
          ? HyperBlurReconstruction.fitted
          : HyperBlurReconstruction.cubic,
    )!;
    final spec = HyperBlurImage.fromField(field);
    final v = [
      bounds.width,
      bounds.height,
      field.image.width.toDouble(),
      field.image.height.toDouble(),
      spec.uvOrigin.dx,
      spec.uvOrigin.dy,
      spec.uvScale.dx,
      spec.uvScale.dy,
    ];
    for (var i = 0; i < 19; i++) {
      shader.setFloat(i, i < v.length ? v[i] : 0);
    }
    if (spec.cachedCubic != fitted)
      throw StateError('Unexpected reconstruction');
    shader.setFloat(18, spec.cachedCubic ? 1 : 0);
    shader.setImageSampler(0, field.image);
    c.drawRect(bounds, Paint()..shader = shader);
  } else {
    c.drawImage(
      src,
      Offset.zero,
      Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: radius,
          sigmaY: radius,
          tileMode: TileMode.clamp,
        ),
    );
  }
  c.drawImage(mask, Offset.zero, Paint()..blendMode = BlendMode.dstIn);
  c.restore();
  final picture = recorder.endRecording();
  final result = picture.toImageSync(w, h);
  final data = (await result.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  result.dispose();
  picture.dispose();
  field?.dispose();
  return data;
}

Future<List<Object>> measure() async {
  await HyperBlurShaders.warmUp(strict: true);
  final rows = <Object>[];
  for (final w in [1920, 3840]) {
    final h = w * 9 ~/ 16;
    double radius = 64;
    final calibration = <List<num>>[];
    for (final scene in scenes) {
      final src = await decode('$w-$scene'),
          mask = await decode('$w-$scene-mask');
      for (final img in [src, mask]) {
        if (img.width != w || img.height != h)
          throw StateError('Unexpected image size');
      }
      if (scene == 'edge') {
        double best = double.infinity;
        double candidate = 64;
        for (int step = 0; step < 4; step++) {
          final rgba = await draw(src, mask, false, candidate);
          int width = 0;
          for (int x = -256; x <= 256; x++) {
            int value = rgba.getUint8(((h ~/ 2) * w + w ~/ 2 + x) * 4);
            if (value >= 26 && value <= 229) width++;
          }
          calibration.add([candidate, width]);
          if (width < 2 || width >= 510) throw StateError('No measurable blur');
          if ((width - 162).abs() < best) {
            best = (width - 162).abs().toDouble();
            radius = candidate;
          }
          if (best <= 4) break;
          candidate = (candidate * 162 / width).clamp(8.0, 192.0);
        }
      }
      final times = {true: <int>[], false: <int>[]};
      for (int r = -2; r < 10; r++) {
        for (final hyper in [r.isEven, r.isOdd]) {
          final timer = Stopwatch()..start();
          final data = await draw(src, mask, hyper, radius);
          timer.stop();
          if (data.lengthInBytes != w * h * 4)
            throw StateError('Invalid readback');
          if (r >= 0) times[hyper]!.add(timer.elapsedMicroseconds);
          if (r == 9) {
            int red(int x, int y) => data.getUint8((y * w + x) * 4);
            rows.add({
              'width': w,
              'scene': scene,
              'method': hyper ? (fitted ? 'Fitted' : 'HyperBlur') : 'Flutter',
              'radius': hyper ? 64 : radius,
              if (scene == 'edge' && !hyper) 'calibration': calibration,
              'us': times[hyper],
              'red': scene == 'edge'
                  ? [
                      for (int x = -256; x <= 256; x += 2)
                        red(w ~/ 2 + x, h ~/ 2),
                    ]
                  : [
                      for (int y = 0; y < 18; y++)
                        for (int x = 0; x < 32; x++)
                          red((2 * x + 1) * w ~/ 64, (2 * y + 1) * h ~/ 36),
                    ],
            });
          }
        }
      }
      src.dispose();
      mask.dispose();
    }
  }
  return rows;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.expand());
  await WidgetsBinding.instance.endOfFrame;
  try {
    if (Platform.isMacOS && Platform.environment['HB_EXPORT'] == 'yes') {
      final out = await Directory.systemTemp.createTemp('hb_fixtures');
      await generate(out);
      debugPrintSynchronously('HB_EXPORT ${out.path}');
    } else {
      final data = jsonEncode(await measure());
      if (Platform.isMacOS) {
        final dir = await Directory.systemTemp.createTemp('hb_replay');
        final file = File('${dir.path}/result.json');
        await file.writeAsString(data);
        debugPrintSynchronously('HB_EXPORT ${file.path}');
      } else {
        await channel.invokeMethod('done', data);
      }
    }
  } catch (e, s) {
    debugPrintSynchronously('HB_FAILED $e $s');
    if (!Platform.isMacOS)
      await channel.invokeMethod('done', jsonEncode({'error': '$e'}));
  }
}
