import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:hyperblur/hyperblur.dart';

part 'glass.dart';

const names = {
  'atlas': 'HyperBlur   /   Shared atlas',
  'strips': 'HyperBlur   /   Separate clips',
  'dense': 'HyperBlur   /   Dense atlas',
  'engine': 'Flutter   /   Image filters',
  'backdrop': 'Flutter   /   Backdrop filters',
  'grid': 'Flutter   /   Dense grid filters',
  'small': 'Flutter   /   Eighth-scale filters',
};
const channel = MethodChannel('org.hyperblur.replay');
final env = Platform.environment;
final mode = Platform.isAndroid ? 'bench' : env['HB_ACTION'] ?? 'play';
final key = GlobalKey();
late ui.FragmentProgram scenes, pattern, light;
const paired = bool.fromEnvironment('HB_PAIRED');
const extended = bool.fromEnvironment('HB_EXTENDED');
const stress = bool.fromEnvironment('HB_STRESS');
const strengths = [48.0, 56.0, 64.0, 72.0, 80.0, 88.0, 96.0, 104.0];
List<int> indices(int n) => switch (n) {
  1 => [2],
  2 => [0, 7],
  4 => [0, 2, 4, 7],
  8 => List.generate(8, (i) => i),
  _ => throw RangeError('levels'),
};
List<double> select(List<double> values, int n) => [
  for (final i in indices(n)) values[i],
];
typedef Trial = ({String method, int count});

ui.Image render(int width, int height, void Function(Canvas c) draw) {
  final recorder = ui.PictureRecorder();
  draw(Canvas(recorder));
  final pic = recorder.endRecording();
  final image = pic.toImageSync(width, height);
  pic.dispose();
  return image;
}

class Frame {
  final ui.Image full;
  final HyperBlurAtlas? atlas;
  final ui.Image? small;
  Frame(this.full, this.atlas, this.small);
  void dispose() {
    full.dispose();
    atlas?.dispose();
    small?.dispose();
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }
  pattern = await ui.FragmentProgram.fromAsset('probe.frag');
  light = await ui.FragmentProgram.fromAsset('light.frag');
  await HyperBlurShaders.warmUp(strict: true);
  scenes = await ui.FragmentProgram.fromAsset('scenes.frag');
  await Future<void>.delayed(const Duration(milliseconds: 700));
  runApp(
    const Directionality(textDirection: TextDirection.ltr, child: FocusStudy()),
  );
}

class FocusStudy extends StatefulWidget {
  const FocusStudy({super.key});
  @override
  State<FocusStudy> createState() => _FocusState();
}

class _FocusState extends State<FocusStudy>
    with SingleTickerProviderStateMixin {
  final generator = scenes.fragmentShader();
  final diagnostic = pattern.fragmentShader();
  final lamps = List.generate(8, (_) => light.fragmentShader());
  final textures = <String, List<Object>>{};
  // Adjacent runs differ only by enabling the blur work. Alternate
  // which goes first on each repeat to limit ordering effects.
  final enabled = <bool>[];
  bool get blurOn =>
      !paired ||
      probe ||
      mode != 'bench' ||
      trial >= enabled.length ||
      enabled[trial];
  final loads = <int>[];
  int shift = 0;
  final reducers = <ui.FragmentShader>[];
  final passes = <Trial, HyperBlurAtlasPipeline>{};
  final calibrated = <String, List<double>>{};
  final calibration = <String, List<Object>>{};
  final trials = <Trial>[];
  final measurements = <Object>[];
  final log = <ui.FrameTiming>[];
  late Ticker clock;
  double time = 0, start = 0, elapsed = 0;
  Offset? touch;
  Frame? frame;
  bool probe = false, active = false, finished = false;
  int trial = 0, first = -1;
  int get samples => int.parse(
    env['HB_SAMPLES'] ??
        (paired
            ? '200'
            : extended
            ? '450'
            : '100'),
  );
  final methods =
      (env['HB_METHODS'] ??
              (paired || extended
                  ? 'atlas,dense,engine,grid,small'
                  : stress
                  ? 'atlas,dense,engine,small'
                  : 'atlas,strips,dense,engine,backdrop,small'))
          .split(',');
  final counts =
      (env['HB_COUNTS'] ?? ((stress || extended || paired) ? '8' : '1,8'))
          .split(',')
          .map(int.parse)
          .toList();
  int get repeats => int.parse(
    env['HB_REPEAT'] ??
        (paired
            ? '4'
            : Platform.isAndroid && !extended
            ? '2'
            : '3'),
  );
  late Trial current;
  late Size fixed;
  late double dpr;
  double get refresh => View.of(context).display.refreshRate;
  int pending = 0;
  final stamps = <int>[];
  Directory? folder;
  int minRings = 101, maxRings = 0;

  @override
  void initState() {
    super.initState();
    for (final m in methods) {
      calibrated[m] = List.of(strengths);
      calibration[m] = [];
    }
    current = (method: methods.first, count: counts.last);
    clock = createTicker(tick);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      begin().catchError((Object e, StackTrace s) async {
        debugPrintSynchronously('HB_FAILED $e $s');
        if (Platform.isAndroid)
          await channel.invokeMethod('done', jsonEncode({'error': '$e'}));
      });
    });
  }

  Future<void> begin() async {
    final view = View.of(context);
    dpr = view.devicePixelRatio;
    fixed = view.physicalSize;
    if (!Platform.isAndroid &&
        mode != 'play' &&
        fixed.width != double.parse(env['HB_WIDTH'] ?? '1920')) {
      throw StateError('Unexpected size $fixed');
    }
    if (mode == 'bench') {
      probe = true;
      for (final m in methods) {
        current = (method: m, count: 8);
        await calibrate(m);
        if (!stress && !paired) await checkTexture(m);
        shift = 0;
      }
      probe = false;
      final rng = math.Random(4821);
      for (int i = 0; i < repeats; i++) {
        final round = [
          for (final load in (stress ? [0, 2, 4, 8] : [0]))
            for (final m in methods)
              for (final n in counts)
                (load: load, choice: (method: m, count: n)),
        ]..shuffle(rng);
        for (final item in round) {
          for (final on in (paired ? [i.isEven, i.isOdd] : [true])) {
            trials.add(item.choice);
            loads.add(item.load);
            enabled.add(on);
          }
        }
      }
      current = trials.first;
      SchedulerBinding.instance.addTimingsCallback(onTimings);
    } else if (mode == 'record') {
      folder = await Directory.systemTemp.createTemp('hb_focus_');
    }
    setState(() {
      active = true;
    });
    clock.start();
  }

  Future<void> calibrate(String m) async {
    final best = List.filled(8, 1e9);
    final radii = calibrated[m]!;
    final chosen = List.of(radii);
    final atlas = m == 'atlas' || m == 'dense' || m == 'strips';
    final steps = atlas ? 1 : 4;
    for (int step = 0; step <= steps; step++) {
      if (step == steps) {
        radii.setAll(0, chosen);
      }
      setState(() {});
      await SchedulerBinding.instance.endOfFrame;
      final image =
          await (key.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: dpr);
      final bytes = (await image.toByteData())!;
      final w = image.width, h = image.height;
      image.dispose();
      final widths = <int>[];
      final scan = <List<int>>[];
      final before = List.of(radii);
      for (int k = 0; k < 8; k++) {
        final y = ((k + .5) * h / 8).floor();
        final row = [
          for (int x = w ~/ 2 - 300; x <= w ~/ 2 + 300; x++)
            bytes.getUint8((y * w + x) * 4),
        ];
        final width = row.where((x) => x >= 26 && x <= 229).length;
        if (width == 0 || width >= 590 || row.first > 24 || row.last < 230)
          throw StateError('Calibration $m $k $width ${row.first} ${row.last}');
        widths.add(width);
        if (step == steps)
          scan.add([for (int i = 0; i < row.length; i += 4) row[i]]);
        final goal = strengths[k] * 2.5631;
        final error = (width - goal).abs();
        if (error < best[k]) {
          best[k] = error;
          chosen[k] = radii[k];
        }
        if (step != steps && !atlas && error > 3) {
          radii[k] = (radii[k] * goal / width).clamp(16.0, 256.0);
        }
      }
      calibration[m]!.add({
        'settings': before,
        'widths': widths,
        if (scan.isNotEmpty) 'profiles': scan,
      });
      debugPrintSynchronously('FOCUS $m $step $widths');
    }
  }

  Future<void> checkTexture(String m) async {
    final rows = textures[m] = [];
    // Eight one-pixel translations include a complete cycle of the
    // 1/8-scale control's horizontal sampling grid. Readbacks are untimed.
    for (shift = 0; shift < 8; shift++) {
      setState(() {});
      await SchedulerBinding.instance.endOfFrame;
      final image =
          await (key.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: dpr);
      final w = image.width, h = image.height;
      final data = (await image.toByteData())!;
      image.dispose();
      final bars = <List<double>>[];
      for (int k = 0; k < 8; k++) {
        final mid = ((k + .5) * h / 8).floor();
        int g = 0, b = 0, n = 0;
        for (int y = mid - 4; y < mid + 4; y++) {
          for (int x = w ~/ 2 - 128; x < w ~/ 2 + 128; x++) {
            final off = (y * w + x) * 4;
            g += data.getUint8(off + 1);
            b += data.getUint8(off + 2);
            n++;
          }
        }
        bars.add([g / n, b / n]);
      }
      rows.add(bars);
    }
  }

  void tick(Duration dt) {
    if (finished) return;
    elapsed = dt.inMicroseconds / 1e6;
    if (mode == 'record') {
      final us = dt.inMicroseconds - 800000;
      if (us >= 8000000) {
        finished = true;
        clock.stop();
        closeVideo();
        return;
      }
      if (us >= 0 && pending < 3) {
        pending++;
        SchedulerBinding.instance.addPostFrameCallback((_) {
          capture(us);
        });
      }
      setState(() {
        time = us / 1e6;
      });
    } else {
      setState(() {
        time = elapsed - start;
      });
    }
  }

  Future<void> capture(int us) async {
    final image =
        (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
            .toImageSync(pixelRatio: dpr);
    try {
      final bytes = (await image.toByteData())!;
      await File(
        '${folder!.path}/$us.rgba',
      ).writeAsBytes(bytes.buffer.asUint8List());
      stamps.add(us);
    } finally {
      image.dispose();
      pending--;
    }
  }

  Future<void> closeVideo() async {
    while (pending > 0) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    debugPrintSynchronously(
      'HB_DONE ${jsonEncode({'folder': folder!.path, 'width': fixed.width, 'height': fixed.height, 'sourceWidth': frame!.full.width, 'sourceHeight': frame!.full.height, 'framesUs': stamps..sort(), 'minRings': minRings, 'maxRings': maxRings})}',
    );
  }

  void onTimings(List<ui.FrameTiming> frames) {
    if (first < 0 || finished) return;
    log.addAll(frames.where((f) => f.frameNumber >= first));
    if (log.length < samples + 24) return;
    final measured = log.skip(24).take(samples);
    final row = {
      'method': current.method,
      if (paired) 'enabled': enabled[trial],
      'lights': loads[trial],
      'count': current.count,
      'minRings': minRings,
      'maxRings': maxRings,
      'first': first,
      'width': frame!.full.width,
      'height': frame!.full.height,
      'frames': [for (final f in measured) f.frameNumber],
      'vsync': [
        for (final f in measured)
          f.timestampInMicroseconds(ui.FramePhase.vsyncStart),
      ],
      'ui': [for (final f in measured) f.buildDuration.inMicroseconds],
      'raster': [for (final f in measured) f.rasterDuration.inMicroseconds],
      'total': [for (final f in measured) f.totalSpan.inMicroseconds],
    };
    measurements.add(row);
    debugPrintSynchronously('FOCUS ${trial + 1}/${trials.length} $current');
    log.clear();
    trial++;
    if (trial >= trials.length) {
      finished = true;
      clock.stop();
      final text = jsonEncode({
        'width': fixed.width,
        'height': fixed.height,
        'dpr': dpr,
        'refresh': refresh,
        'calibration': calibration,
        'textures': textures,
        'samples': samples,
        'runs': measurements,
      });
      if (Platform.isAndroid) {
        channel.invokeMethod('done', text);
      } else {
        save(text);
      }
    } else {
      first = -1;
      minRings = 101;
      maxRings = 0;
      start = elapsed;
      current = trials[trial];
      setState(() {
        time = 0;
      });
    }
  }

  Future<void> save(String text) async {
    final dir = await Directory.systemTemp.createTemp('focus_');
    final file = File('${dir.path}/focus.json');
    await file.writeAsString(text);
    debugPrintSynchronously('HB_DONE ${file.path}');
  }

  Frame source(Size size, List<double> levels) {
    final w = size.width.round(), h = size.height.round();
    generator
      ..setFloat(0, w.toDouble())
      ..setFloat(1, h.toDouble())
      ..setFloat(2, time)
      ..setFloat(3, 0);
    final image = render(w, h, (c) {
      if (probe) {
        diagnostic
          ..setFloat(0, w.toDouble())
          ..setFloat(1, shift.toDouble());
        c.drawRect(Offset.zero & size, Paint()..shader = diagnostic);
      } else {
        c.drawRect(Offset.zero & size, Paint()..shader = generator);
      }
    });
    if (!blurOn) return Frame(image, null, null);
    HyperBlurAtlas? atlas;
    ui.Image? small;
    if (current.method == 'atlas' ||
        current.method == 'dense' ||
        current.method == 'strips') {
      final p = passes.putIfAbsent(
        current,
        () => HyperBlurAtlasPipeline(levels, dense: current.method == 'dense'),
      );
      atlas = p.processImage(image)!;
    } else if (current.method == 'grid') {
      // Same dense 4 x 4 x 2 reduction, borders, atlas dimensions and
      // union clip. Only the filtering passes use Flutter's Gaussian.
      var reduced = image;
      for (int i = 0; i < 3; i++) {
        final step = i == 2 ? 2 : 4;
        final pad = i == 0 ? 16 : 0;
        if (i == reducers.length)
          reducers.add(HyperBlurShaders.downsampleProgram!.fragmentShader());
        final s = reducers[i]
          ..setFloat(0, reduced.width.toDouble())
          ..setFloat(1, reduced.height.toDouble())
          ..setFloat(2, step.toDouble())
          ..setFloat(3, 0)
          ..setFloat(4, 0)
          ..setFloat(5, 0)
          ..setFloat(6, pad.toDouble())
          ..setFloat(7, 0)
          ..setImageSampler(0, reduced);
        final x = (reduced.width + step - 1) ~/ step + 2 * pad;
        final y = (reduced.height + step - 1) ~/ step + 2 * pad;
        final next = render(
          x,
          y,
          (c) => c.drawRect(
            Rect.fromLTWH(0, 0, x.toDouble(), y.toDouble()),
            Paint()..shader = s,
          ),
        );
        if (!identical(reduced, image)) reduced.dispose();
        reduced = next;
      }
      final x = reduced.width, y = reduced.height;
      small = render(x, y * levels.length, (c) {
        for (int k = 0; k < levels.length; k++) {
          final origin = Offset(0, (k * y).toDouble());
          final r = math.sqrt(
            math.max(.01, levels[k] * levels[k] / 1024 - .25),
          );
          c.save();
          c.clipRect(
            origin & Size(x.toDouble(), y.toDouble()),
            doAntiAlias: false,
          );
          c.drawImage(
            reduced,
            origin,
            Paint()
              ..imageFilter = ui.ImageFilter.blur(
                sigmaX: r,
                sigmaY: r,
                tileMode: TileMode.clamp,
              ),
          );
          c.restore();
        }
      });
      reduced.dispose();
    } else if (current.method == 'small') {
      final x = (w + 7) ~/ 8, y = (h + 7) ~/ 8;
      final reduced = render(x, y, (c) {
        c.drawImageRect(
          image,
          Offset.zero & size,
          Rect.fromLTWH(0, 0, x.toDouble(), y.toDouble()),
          Paint()..filterQuality = FilterQuality.medium,
        );
      });
      small = render(x, y * levels.length, (c) {
        for (int k = 0; k < levels.length; k++) {
          final rect = Rect.fromLTWH(
            0,
            (k * y).toDouble(),
            x.toDouble(),
            y.toDouble(),
          );
          final r = levels[k] / 8;
          c.save();
          c.clipRect(rect, doAntiAlias: false);
          c.drawImage(
            reduced,
            rect.topLeft,
            Paint()
              ..imageFilter = ui.ImageFilter.blur(
                sigmaX: r,
                sigmaY: r,
                tileMode: TileMode.clamp,
              ),
          );
          c.restore();
        }
      });
      reduced.dispose();
    }
    return Frame(image, atlas, small);
  }

  @override
  Widget build(BuildContext context) {
    final view = View.of(context);
    final dimensions = view.physicalSize;
    final size = dimensions / view.devicePixelRatio;
    if (!probe && !active) return const SizedBox.expand();
    if (dimensions != fixed && mode != 'play') throw StateError('Size changed');
    final radii = select(calibrated[current.method]!, current.count);
    final old = frame;
    final f = source(dimensions, radii);
    frame = f;
    if (old != null)
      SchedulerBinding.instance.addPostFrameCallback((_) {
        old.dispose();
      });
    if (active && first < 0)
      first = view.platformDispatcher.frameData.frameNumber;
    final shapes = Islands(current.count, time, size, touch, probe: probe);
    if (!probe) {
      minRings = math.min(minRings, shapes.rings);
      maxRings = math.max(maxRings, shapes.rings);
    }
    final content = RepaintBoundary(
      key: key,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (current.method == 'backdrop') ...[
            RawImage(
              image: f.full,
              fit: BoxFit.fill,
              filterQuality: FilterQuality.none,
            ),
            for (int k = 0; k < current.count; k++)
              ClipPath(
                clipper: ShapeClip(shapes.groups[k]),
                child: BackdropFilter(
                  filter: ui.ImageFilter.blur(
                    sigmaX: radii[k] / dpr,
                    sigmaY: radii[k] / dpr,
                    tileMode: TileMode.clamp,
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
          ],
          CustomPaint(
            painter: FocusPaint(
              shapes,
              f,
              current.method,
              radii,
              dpr,
              probe,
              blurOn,
            ),
          ),
          if (stress && !probe && trial < loads.length && loads[trial] > 0)
            CustomPaint(painter: Lights(lamps, loads[trial], time)),
        ],
      ),
    );
    if (mode != 'play') return content;
    return Listener(
      onPointerMove: (e) {
        touch = Offset(
          e.localPosition.dx * 960 / size.width,
          e.localPosition.dy * 540 / size.height,
        );
      },
      onPointerUp: (e) {
        touch = null;
      },
      child: content,
    );
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(onTimings);
    clock.dispose();
    for (final p in passes.values) {
      p.dispose();
    }
    frame?.dispose();
    for (final s in reducers) {
      s.dispose();
    }
    diagnostic.dispose();
    for (final l in lamps) {
      l.dispose();
    }
    generator.dispose();
    super.dispose();
  }
}
