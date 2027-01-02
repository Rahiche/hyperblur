// Native Flutter profile runner. Physical pixels throughout except the
// preview controls. Every method is handed the very same full-sized source.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:hyperblur/hyperblur.dart';
import 'package:hyperblur/weave.dart';

part 'impeller/pass.dart';
part 'fine.dart';
part 'architecture/lanes.dart';
part 'architecture/tiles.dart';
part 'paired.dart';

final env = Platform.environment;
final action = env['HB_ACTION'] ?? 'play';
final width = int.parse(env['HB_WIDTH'] ?? '1920');
final height = width * 9 ~/ 16;
final sigma = double.parse(env['HB_SIGMA'] ?? '64');
final methods =
    env['HB_METHODS']?.split(',') ??
    ['stable', 'area', 'minimax', 'engine', 'weave'];
final samples = int.parse(env['HB_SAMPLES'] ?? '96');
final repeat = int.parse(env['HB_REPEAT'] ?? '3');
final out = Directory.systemTemp.createTempSync('weave_');
final rows = <Object>[];
final widths = <String, int>{};
final settings = <String, double>{};
final random = math.Random(seed);
final bounds = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
late final HyperBlurWeave weave, joined;
const variants = {'stable', 'area', 'stableField', 'stableCompact'};
final livePipes = <String, HyperBlurWeave>{};
late final ui.FragmentShader scenes, probe, fused;
final single = HyperBlurAtlasPipeline([sigma]);
final dense = HyperBlurAtlasPipeline(
  [sigma],
  dense: true,
  bilinearReduction: true,
);
final sparse = {
  for (final p in HyperBlurSparsePattern.values)
    p.name: HyperBlurAtlasPipeline.experimental(pattern: p),
};

Future<void> done() async {
  final metal = env['HB_METAL'] == '1'
      ? await const MethodChannel(
          'weave/timing',
        ).invokeListMethod<dynamic>('log')
      : null;
  File('${out.path}/data.json').writeAsStringSync(
    jsonEncode({
      if (_passDevice != null)
        'pass': {
          'device': _passDevice,
          ...?await _pass.invokeMapMethod<String, dynamic>('stats'),
        },
      'metal': ?metal,
      'hardware': ?hardware,
      'width': width,
      'height': height,
      'sigma': sigma,
      'widths': widths,
      'settings': settings,
      'methods': methods,
      'paired': paired,
      'samples': samples,
      'seed': seed,
      'resident': resident,
      'scene': motionIndex,
      'rows': rows,
      'action': action,
      if (quarters) 'substeps': 4,
    }),
  );
  debugPrintSynchronously('WEAVE_DONE ${out.path}');
}

ui.Image raster(int w, int h, void Function(Canvas c) draw) {
  final rec = ui.PictureRecorder();
  draw(Canvas(rec));
  final pic = rec.endRecording();
  final image = pic.toImageSync(w, h);
  pic.dispose();
  return image;
}

void paintScene(Canvas c, int index, double t, {bool filtered = false}) {
  final shader = index < 0 ? probe : scenes;
  shader
    ..setFloat(0, bounds.width)
    ..setFloat(1, bounds.height)
    ..setFloat(2, index < 0 ? -1.0 - index : t)
    ..setFloat(3, index < 0 ? t : index.toDouble());
  final paint = Paint()..shader = shader;
  if (filtered) {
    final s = settings['enginePaint'] ?? sigma;
    paint.imageFilter = ui.ImageFilter.blur(
      sigmaX: s,
      sigmaY: s,
      tileMode: TileMode.clamp,
    );
  }
  c.drawRect(bounds, paint);
}

ui.Image scene(int index, double t, {bool chip = false}) {
  return raster(
    chip ? width + 1 : width,
    height,
    (c) => paintScene(c, index, t),
  );
}

Future<ui.Image> photo(String name) async {
  final data = await rootBundle.load('$name.jpg');
  final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  return image;
}

Rect area(ui.Image img) =>
    Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble());

void engine(Canvas c, ui.Image src, double s) {
  c.drawImage(
    src,
    Offset.zero,
    Paint()
      ..imageFilter = ui.ImageFilter.blur(
        sigmaX: s,
        sigmaY: s,
        tileMode: TileMode.clamp,
      ),
  );
}

void blur(Canvas c, ui.Image src, String method) {
  final rect = area(src);
  final s = settings[method] ?? sigma;
  if (method == 'chip') {
    drawChip(c, src);
  } else if (method == 'clear') {
    c.drawImage(src, Offset.zero, Paint());
  } else if (method == 'engine') {
    engine(c, src, s);
  } else if (method == 'small' || method == 'linear') {
    final step = method == 'small' ? 8 : 32;
    final w = (src.width / step).ceil(), h = (src.height / step).ceil();
    final grid = raster(
      w,
      h,
      (g) => g.drawImageRect(
        src,
        rect,
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        Paint()
          ..filterQuality = method == 'small'
              ? FilterQuality.medium
              : FilterQuality.low,
      ),
    );
    final filtered = raster(w, h, (g) => engine(g, grid, s / step));
    c.drawImageRect(
      filtered,
      area(filtered),
      rect,
      Paint()..filterQuality = FilterQuality.low,
    );
    grid.dispose();
    filtered.dispose();
  } else if (method == 'fused' || method == 'twin') {
    final w = (src.width + 31) ~/ 32 + 12, h = (src.height + 31) ~/ 32 + 12;
    final b = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
    fused
      ..setFloat(0, rect.width)
      ..setFloat(1, rect.height)
      ..setImageSampler(0, src, filterQuality: FilterQuality.low);
    final radius = math.sqrt(math.max(.01, s * s / 1024 - .25));
    ui.ImageFilter gaussian(double v) =>
        ui.ImageFilter.blur(sigmaX: v, sigmaY: v, tileMode: TileMode.clamp);
    final part = gaussian(radius / math.sqrt2);
    final filter = method == 'twin'
        ? ui.ImageFilter.compose(outer: part, inner: part)
        : gaussian(radius);
    final img = raster(
      w,
      h,
      (g) => g.drawRect(
        b,
        Paint()
          ..shader = fused
          ..imageFilter = filter,
      ),
    );
    c.save();
    c.clipRect(rect, doAntiAlias: false);
    c.drawImageRect(
      img,
      b,
      Rect.fromLTWH(-192, -192, 32 * b.width, 32 * b.height),
      Paint()..filterQuality = FilterQuality.low,
    );
    c.restore();
    img.dispose();
  } else if (method == "pair") {
    drawPairs(c, src);
  } else if (laneMethods.contains(method)) {
    drawLanes(c, src, method);
  } else if (livePipes.containsKey(method)) {
    final pipeline = livePipes[method]!;
    if (method == 'stableField' || method == 'stableCompact') {
      final field = pipeline.processImage(src);
      field.draw(c, rect);
      field.dispose();
    } else {
      pipeline.drawLive(c, src);
    }
  } else if (method == 'weave' || method == 'joined') {
    final field = (method == 'joined' ? joined : weave).processImage(src);
    field.draw(c, rect);
    field.dispose();
  } else {
    HyperBlurAtlas atlas;
    if (method == 'dense') {
      atlas = dense.processImage(src)!;
      if (!dense.usedBilinearReduction) throw StateError('Dense fallback');
    } else {
      final p = sparse[method]!;
      final grid = p.reduceImage(src)!;
      if (p.usedSparsePattern?.name != method) {
        throw StateError('Sparse fallback');
      }
      atlas = single.filterReduced(
        grid,
        sourceWidth: src.width,
        sourceHeight: src.height,
      )!;
      grid.dispose();
    }
    atlas.drawLevel(c, 0, rect);
    atlas.dispose();
  }
}

Future<ui.Image> render(
  ui.Image src,
  String m, {
  int? index,
  double time = 0,
}) async {
  if (screenReady && index != null) return captureScene(m, index, time);
  if (m == 'enginePaint') {
    if (index != null) {
      return raster(
        width,
        height,
        (c) => paintScene(c, index, time, filtered: true),
      );
    }
    return raster(src.width, src.height, (c) => engine(c, src, settings[m]!));
  }
  if (!passMarkers.containsKey(m)) {
    return raster(src.width, src.height, (c) => blur(c, src, m));
  }
  if (direct) {
    final target = raster(src.width, src.height, (c) {
      tagPass(c, m);
      if (index == null) {
        c.drawImage(src, Offset.zero, Paint());
      } else {
        paintScene(c, index, time);
      }
    });
    if (m == 'layer' || m == 'tent' || m == 'tent8') {
      return composeLayer(target);
    }
    return target;
  }
  final tagged = index != null
      ? scene(index, time, chip: true)
      : raster(
          src.width + 1,
          src.height,
          (c) => c.drawImage(src, Offset.zero, Paint()),
        );
  final image = raster(src.width, src.height, (c) => drawChip(c, tagged));
  tagged.dispose();
  return image;
}

Future<ByteData> bytes(ui.Image result) async {
  try {
    return (await result.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  } finally {
    result.dispose();
  }
}

Future<void> calibrate() async {
  final edge = scene(-1, 0);
  for (final m in methods) {
    if (m == 'clear') continue;
    final tune = [
      'engine',
      'enginePaint',
      'small',
      'linear',
      'fused',
      'twin',
    ].contains(m);
    final target = sigma * 2.563103;
    double best = double.infinity, choice = sigma, candidate = sigma;
    final sweep = m == 'fused' || m == 'twin';
    for (
      int i = 0;
      i <
          (sweep
              ? 31
              : tune
              ? 6
              : 1);
      i++
    ) {
      if (sweep) candidate = sigma * (.90 + i * .02);
      settings[m] = candidate;
      final raw = await bytes(await render(edge, m, index: -1));
      int count = 0;
      for (int x = 0; x < width; x++) {
        final v = raw.getUint8(4 * (width * (height ~/ 2) + x));
        if (v >= 26 && v <= 229) count++;
      }
      final error = (count - target).abs();
      if (error < best) {
        widths[m] = count;
        choice = candidate;
        best = error;
      }
      if (error <= 1 || count == 0) break;
      candidate = (candidate * target / count).clamp(8.0, 160.0);
    }
    settings[m] = choice;
  }
  edge.dispose();
}

Future<void> save(String name, ui.Image img) async {
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  await File('${out.path}/$name.png').writeAsBytes(png!.buffer.asUint8List());
  img.dispose();
}

Future<void> quality() async {
  for (final name in [
    'alpine_golden',
    'tokyo_neon',
    'edge',
    'orbit',
    'tide',
    'drift',
  ]) {
    // Score the smaller photos in picture mode before opening the
    // extended-range Flutter surface for the full-size scenes.
    if (name == 'edge' && env['HB_CAPTURE'] == '1') await startCapture();
    final index = ['orbit', 'tide', 'drift'].indexOf(name);
    final source = name.contains('_') ? await photo(name) : scene(index, 2.5);
    for (final m in methods) {
      await save(
        '$name-$m',
        await render(
          source,
          m,
          index: name.contains('_') ? null : index,
          time: 2.5,
        ),
      );
    }
    if (screenReady && !name.contains('_')) {
      source.dispose();
      await save(name, await captureScene('clear', index, 2.5));
    } else {
      await save(name, source);
    }
  }
  // Follow fixed points through all 32 integer shifts of the comb.
  final previous = <String, List<int>>{};
  for (int t = 0; t < 32; t++) {
    final src = scene(-2, t.toDouble());
    for (final m in methods) {
      final data = await bytes(
        await render(src, m, index: -2, time: t.toDouble()),
      );
      int maxComb = 0;
      final values = <int>[];
      for (int y = 200; y < height - 200; y += 8) {
        for (int x = 232; x < width - 200; x += 8) {
          final i = 4 * (y * width + x - t);
          maxComb = math.max(maxComb, (data.getUint8(i) - 8).abs());
          values.add(data.getUint8(i + 1));
          values.add(data.getUint8(i + 2));
        }
      }
      if (values.isEmpty) throw StateError('Use width >= 960');
      final last = previous[m];
      final diff = [0, 0];
      if (last != null) {
        for (int i = 0; i < values.length; i++) {
          final d = values[i] - last[i];
          diff[i % 2] += d * d;
        }
      }
      rows.add({
        'method': m,
        'shift': t,
        'comb': maxComb,
        'n': values.length ~/ 2,
        'sse': diff,
      });
      previous[m] = values;
    }
    src.dispose();
  }
  await done();
}

// Batch dispatches and synchronize on a small mosaic. Each output
// occupies a distinct cell, so none of the submitted work is occluded.
Future<ByteData> fields(List<ui.Image> inputs, String method) {
  if (method == 'engine') {
    throw ArgumentError('Use full-size tests for the engine');
  }
  const batch = 12;
  final w = (width + 31) ~/ 32, h = (height + 31) ~/ 32;
  return bytes(
    raster(w, batch * h, (c) {
      for (int j = 0; j < batch; j++) {
        c.save();
        c.translate(0, j * h.toDouble());
        c.scale(w / width, h / height);
        blur(c, inputs[j % inputs.length], method);
        c.restore();
      }
    }),
  );
}

Future<void> exportFrames() async {
  final inputs = [for (int i = 0; i < 3; i++) scene(i, 2.5)];
  for (int i = -6; i < samples; i++) {
    final order = [...methods]..shuffle(random);
    for (final m in order) {
      final watch = Stopwatch()..start();
      final data = action == 'fields'
          ? await fields(inputs, m)
          : await bytes(await render(inputs[i % 3], m));
      watch.stop();
      if (action != 'fields' && data.lengthInBytes != width * height * 4) {
        throw StateError('Short output');
      }
      if (i >= 0) {
        rows.add({'method': m, 'i': i, 'us': watch.elapsedMicroseconds});
      }
    }
  }
  for (final input in inputs) {
    input.dispose();
  }
  await done();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (error) {
    debugPrintSynchronously('WEAVE_FAILED ${error.exception} ${error.stack}');
    exit(2);
  };
  await HyperBlurShaders.warmUp(strict: true);
  weave = await HyperBlurWeave.load(sigma: sigma);
  for (final m in methods.where(variants.contains)) {
    livePipes[m] = m == 'stable' || m == 'area'
        ? await HyperBlurWeave.live(sigma: sigma, useMipmaps: m == 'stable')
        : await HyperBlurWeave.load(
            sigma: sigma,
            combine: m == 'stableField',
            sampling: WeaveSampling.mipmap,
          );
  }
  if (methods.contains('joined')) {
    joined = await HyperBlurWeave.load(sigma: sigma, combine: true);
    if (!joined.combined) throw UnsupportedError('Need Impeller for joined');
  }
  scenes = (await ui.FragmentProgram.fromAsset('scenes.frag')).fragmentShader();
  probe = (await ui.FragmentProgram.fromAsset('probe.frag')).fragmentShader();
  fused = (await ui.FragmentProgram.fromAsset(
    'packages/hyperblur/shaders/hyperblur_weave.frag',
  )).fragmentShader();
  if (action == 'play' &&
      Platform.isMacOS &&
      sigma == 64 &&
      width % 32 == 0 &&
      !methods.contains('chip')) {
    try {
      await setupPass();
      methods.insert(1, 'chip');
    } on PlatformException catch (e) {
      debugPrint('On-chip experiment unavailable: $e');
    }
  } else if (methods.any(passMarkers.containsKey)) {
    await setupPass();
  }
  if (methods.contains("pair")) await preparePairs();
  if (methods.any(laneMethods.contains)) {
    lanes = (await ui.FragmentProgram.fromAsset('lanes.frag')).fragmentShader();
  }
  if (action == 'present') {
    runApp(
      const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: MetalPreview(),
      ),
    );
    return;
  }
  if (action.startsWith("tile")) {
    await tileStudy();
    return;
  }
  await calibrate();
  if (methods.any(
    (m) =>
        passMarkers.containsKey(m) &&
        widths[m] !=
            (const {'write': 164, 'tent': 166, 'tent8': 166}[m] ?? 162),
  )) {
    throw StateError('WEAVE_FAILED On-chip calibration failed: $widths');
  }
  if (resident) {
    for (int i = 0; i < 12; i++) {
      pool.add(scene(motionIndex, i / 60));
    }
  }
  if (action == 'fine' && env['HB_CAPTURE'] == '1') await startCapture();
  switch (action) {
    case 'fine':
      await fine();
    case 'quality':
      await quality();
    case 'fields':
    case 'export':
      await exportFrames();
    default:
      runApp(const MaterialApp(debugShowCheckedModeBanner: false, home: Lab()));
  }
}

class Lab extends StatefulWidget {
  const Lab({super.key});
  @override
  State<Lab> createState() => _LabState();
}

class _LabState extends State<Lab> with SingleTickerProviderStateMixin {
  final clock = ValueNotifier<double>(0);
  late final Ticker ticker;
  final log = <ui.FrameTiming>[];
  final live = action == 'live';
  late final List<String> order;
  int trial = 0;
  int first = -1;
  int frame = 0;
  int index = 0;
  double split = .43;
  bool stopped = false;
  final Schedule? schedule = paired ? Schedule() : null;
  String get method => order[trial];

  @override
  void initState() {
    super.initState();
    order = live
        ? [
            for (int r = 0; r < repeat; r++) ...([...methods]..shuffle(random)),
          ]
        : methods;
    if (live) SchedulerBinding.instance.addTimingsCallback(timings);
    ticker = createTicker((elapsed) {
      if (live) {
        final view = View.of(context);
        if (view.physicalSize != bounds.size) {
          if (elapsed.inSeconds > 4) {
            throw StateError('Unexpected size ${view.physicalSize}');
          }
          return;
        }
        if (first < 0) {
          first = view.platformDispatcher.frameData.frameNumber + 1;
          frame = 0;
        }
        final run = schedule;
        if (run != null) {
          if (frame >= run.steps.length) {
            if (frame > run.steps.length + 180) {
              throw StateError(
                'Only ${run.timings.length} of ${run.tags.length} arrived, expected ${repeat * samples * methods.length}, last id ${view.platformDispatcher.frameData.frameNumber}',
              );
            }
            clock.value = (++frame) / 60;
            return;
          }
        }
        clock.value = (++frame) / 60;
      } else {
        clock.value = elapsed.inMicroseconds / 1e6;
      }
    })..start();
  }

  void timings(List<ui.FrameTiming> batch) {
    if (first < 0 || stopped) return;
    if (schedule != null) {
      if (schedule!.record(batch, frame)) {
        stopped = true;
        ticker.stop();
        unawaited(done());
      }
      return;
    }
    log.addAll(batch.where((e) => e.frameNumber >= first));
    if (log.length < 24 + samples) return;
    final frames = log.skip(24).take(samples);
    addTiming(method, frames.toList());
    log.clear();
    first = -1;
    if (trial + 1 == order.length) {
      stopped = true;
      ticker.stop();
      unawaited(done());
    } else {
      setState(() => trial++);
    }
  }

  @override
  void dispose() {
    if (live) SchedulerBinding.instance.removeTimingsCallback(timings);
    ticker.dispose();
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = CustomPaint(
      painter: LabPainter(
        clock,
        method,
        live ? motionIndex : index,
        live ? null : split,
        schedule,
      ),
      size: Size.infinite,
    );
    if (live) return image;
    return Material(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onPanDown: (d) => setState(
              () => split = (d.localPosition.dx / context.size!.width).clamp(
                0.0,
                1.0,
              ),
            ),
            onPanUpdate: (d) => setState(
              () => split = (d.localPosition.dx / context.size!.width).clamp(
                0.0,
                1.0,
              ),
            ),
            child: image,
          ),
          Positioned(
            left: 24,
            top: 22,
            right: 24,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xd0191921),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 10,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'HyperBlur   /   σ ${sigma.round()} px',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 20),
                      for (final m in order)
                        TextButton(
                          onPressed: () =>
                              setState(() => trial = order.indexOf(m)),
                          style: TextButton.styleFrom(
                            foregroundColor: method == m
                                ? Colors.black
                                : Colors.white,
                            backgroundColor: method == m
                                ? const Color(0xffa3eee1)
                                : Colors.transparent,
                          ),
                          child: Text(switch (m) {
                            'joined' => 'Weave · combined',
                            'weave' => 'Original',
                            'chip' => 'On chip',
                            'stable' => 'Weave Live',
                            'area' => 'Full area',
                            'engine' => 'Flutter',
                            'dense' => 'Dense',
                            'minimax' => 'Minimax',
                            _ => m,
                          }),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 24,
            left: 24,
            child: FilledButton.tonal(
              onPressed: () =>
                  setState(() => index = index < 0 ? 0 : (index + 1) % 3),
              child: const Text('Next scene  →'),
            ),
          ),
          if (Platform.isMacOS && sigma == 64)
            Positioned(
              bottom: 24,
              left: 190,
              child: FilledButton.tonal(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MetalPreview(source: index),
                  ),
                ),
                child: const Text('Metal lab'),
              ),
            ),
          Positioned(
            bottom: 24,
            right: 24,
            child: FilledButton.tonal(
              onPressed: () => setState(() {
                index = switch (index) {
                  -3 => -2,
                  -2 => -5,
                  -5 => 0,
                  _ => -3,
                };
                split = .16;
              }),
              child: Text(switch (index) {
                -3 => 'Show stripes',
                -2 => 'Show fine checks',
                -5 => 'Back to city',
                _ => 'Test flicker',
              }),
            ),
          ),
        ],
      ),
    );
  }
}

class LabPainter extends CustomPainter {
  LabPainter(this.clock, this.method, this.index, this.split, this.schedule)
    : super(repaint: clock);
  final ValueNotifier<double> clock;
  final String method;
  final int index;
  final double? split;
  final Schedule? schedule;

  @override
  void paint(Canvas canvas, Size size) {
    final k = math.max(0, (clock.value * 60).round() - 1);
    final pose = schedule?.steps[math.min(k, schedule!.steps.length - 1)];
    if (pose != null && pose.measure && k < schedule!.steps.length) {
      // The dispatcher updates frameData after onBeginFrame. A Ticker
      // runs inside onBeginFrame, so label the actual paint here.
      schedule!.tags[ui.PlatformDispatcher.instance.frameData.frameNumber] = k;
    }
    final t = pose == null ? clock.value : pose.pose / 60;
    final selected = pose?.method ?? method;
    if ((passMarkers.containsKey(selected) && direct) ||
        selected == 'enginePaint') {
      canvas.save();
      canvas.scale(size.width / width, size.height / height);
      if (passMarkers.containsKey(selected)) tagPass(canvas, selected);
      paintScene(canvas, index, t, filtered: selected == 'enginePaint');
      canvas.restore();
      return;
    }
    final src = resident
        ? pool[(pose?.pose ?? k) % pool.length].clone()
        : scene(
            index,
            index < 0 ? (t * 2).floorToDouble() % 32 : t,
            chip: selected == 'chip' && split == null,
          );
    canvas.save();
    canvas.scale(size.width / width, size.height / height);
    final cut = (split ?? 0) * width;
    if (split != null) {
      canvas.drawImage(src, Offset.zero, Paint());
      canvas.save();
      canvas.clipRect(Rect.fromLTRB(cut, 0, bounds.right, bounds.bottom));
    }
    if (selected == 'chip' && split != null) {
      final tagged = scene(
        index,
        index < 0 ? (t * 2).floorToDouble() % 32 : t,
        chip: true,
      );
      drawChip(canvas, tagged);
      tagged.dispose();
    } else {
      blur(canvas, src, selected);
    }
    if (split != null) {
      canvas.restore();
      canvas.drawLine(
        Offset(cut, 0),
        Offset(cut, bounds.bottom),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 2,
      );
      canvas.drawCircle(
        Offset(cut, height * .5),
        13,
        Paint()..color = Colors.white,
      );
    }
    canvas.restore();
    src.dispose();
  }

  @override
  bool shouldRepaint(LabPainter old) =>
      old.method != method || old.split != split || old.index != index;
}
