import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show Int16List, ByteData;
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:hyperblur/hyperblur.dart';

import 'patterns.dart';

part 'glass.dart';
part 'blend.dart';
part 'feed.dart';
part 'widget.dart';
part 'updates.dart';

const names = {
  'gpuStrip5': 'Feed / split mirror',
  'gpuAll5': 'Feed / direct dense',
  'gpuRows5': 'Feed / row profiles',
  'gpuThin5': 'Feed / regular lattice',
  'gpuMirror5': 'Feed / symmetric samples',
  'gpuDirect5': 'On-demand sparse blend',
  'gpuProject5': 'Projected blend / five moments',
  'gpuCopy5': 'Projected blend / full copy',
  'gpuCenter5': 'Blend / cell centers',
  'gpuQuad5': 'Blend / sixteen regions',
  'gpuMinimax5': 'Blend / sparse',
  'project5': 'Projected blend / clip',

  'gpuEngine5': 'Analytic / engine grid',
  'linear5': 'Pan cache / linear',
  'mid5': 'Pan cache / midpoint',
  'pan5': 'Pan cache / fitted',
  'enginePan5': 'Pan cache / Flutter grid',
  'mass5': 'Local area limit / dense',
  'cache5': 'Patch / dense',
  'adaptive5': 'Patch and reuse / dense',
  'gate5': 'Reuse / dense',
  'engineGate5': 'Reuse / Flutter grid',
  'tent5': 'Dense / triangle',
  'boxRegion5': 'Dense / local atlas',
  'shuffleRegion5': 'Shuffled / local atlas',
  'minimax5': 'Minimax / 16 reads',
  'tap5': 'Spectral / 16 reads',
  'shuffle5': 'Shuffled / 16 reads',
  'eight5': 'Shuffled / 8 reads',
  'engineShuffle5': 'Flutter / shuffled grid',
  'motion5': 'Dense / fitted overlap',
  'gauss5': 'Gaussian target / 5 fitted',
  'engine5': 'Flutter grid / 5 levels',
  'engine7': 'Flutter grid / 7 levels',
  'gpuBox5': 'Analytic / 5 fitted',
  'gpuBox7': 'Analytic / 7 standard',
  'gpuBoxGrid': 'Analytic / Flutter grid',
  'gpuSparse5': 'Analytic / spectral',
  'gpuClear': 'Analytic / unfiltered',
  'box5': 'Dense / bilinear 5 fitted',
  'box7': 'Dense / bilinear 7 standard',
  'boxGrid': 'Flutter / bilinear grid',
  'fit4': 'Dense / 4 fitted',
  'fit5': 'Dense / 5 fitted',
  'fit7': 'Dense / 7 fitted',
  'log5': 'Dense / 5 standard',
  'log7': 'Dense / 7 standard',
  'sparse5': 'Spectral / 5 fitted',
  'clear': 'Unfiltered glass',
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
final onPhone = Platform.isAndroid || Platform.isIOS;
final mode = onPhone ? 'bench' : env['HB_ACTION'] ?? 'play';
final key = GlobalKey();
late ui.FragmentProgram scenes, pattern, light, liquid;
const density = bool.fromEnvironment('HB_DENSITY');
const smooth = bool.fromEnvironment('HB_SMOOTH');
const confirm = bool.fromEnvironment('HB_CONFIRM');
const blend = confirm || bool.fromEnvironment('HB_BLEND');
const mobile = bool.fromEnvironment('HB_MOBILE');
const pan = mobile || smooth || bool.fromEnvironment('HB_PAN');
const updates = pan || density || bool.fromEnvironment('HB_UPDATES');
const minimax = bool.fromEnvironment('HB_MINIMAX');
const panel = bool.fromEnvironment('HB_PANEL');
const speed = minimax || panel || bool.fromEnvironment('HB_SPEED');
const overlap = bool.fromEnvironment('HB_OVERLAP');
const families = bool.fromEnvironment('HB_FAMILIES');
const joined = bool.fromEnvironment('HB_JOINED');
const widgetStudy = bool.fromEnvironment('HB_WIDGET');
const live = widgetStudy || joined || bool.fromEnvironment('HB_LIVE');
late HyperBlurDropPainter liveGlass;
const liveGlassMethods = {
  'gpuJoined5',
  'gpuBound5',
  'gpuOpen5',
  'gpuFused5',
  'gpuQuick5',
  'gpuEngineBound5',
};
const liveFlatMethods = {
  'gpuJoined5',
  'gpuFused5',
  'gpuQuick5',
  'gpuFlat5',
  'gpuEngineBound5',
};

bool includeLive(int load, String method) {
  // The clipped references still run in calibration. Single-image
  // workloads have no individual cards to flatten or sample as strips.
  if (method == 'box5' || method == 'clear') return false;
  if (joined) {
    if (method == 'gpuOpen5') return false;
    if (load == 18 && method == 'gpuBound5') return false;
    if (load == 19 && method == 'gpuEngine5') return false;
  }
  const cardOnly = {'gpuFlat5', 'gpuFused5', 'gpuAll5', 'gpuStrip5'};
  return load == 18 || !cardOnly.contains(method);
}

const strips = live || bool.fromEnvironment('HB_STRIPS');
const feed = strips || bool.fromEnvironment('HB_FEED');
const material = feed || blend || mobile || bool.fromEnvironment('HB_MATERIAL');
String pathMethod(String m) =>
    m.startsWith('gpu') ? m[3].toLowerCase() + m.substring(4) : m;
const bilinear =
    updates ||
    speed ||
    overlap ||
    families ||
    material ||
    bool.fromEnvironment('HB_BILINEAR');
const continuous = bilinear || bool.fromEnvironment('HB_CONTINUOUS');
const movingMethods = joined
    ? 'gpuBox5,gpuEngine5,gpuOpen5,gpuBound5,gpuFused5,gpuQuick5,gpuJoined5,gpuEngineBound5,gpuClear,box5,clear'
    : live
    ? 'gpuBox5,gpuEngine5,gpuAll5,gpuStrip5,gpuOpen5,gpuBound5,gpuFlat5,gpuFused5,gpuQuick5,gpuEngineBound5,gpuClear,box5,clear'
    : strips
    ? 'gpuRows5,gpuStrip5,gpuAll5,gpuThin5,gpuMirror5,gpuBox5,gpuEngine5,gpuClear,box5,clear'
    : feed
    ? 'gpuRows5,gpuCopy5,gpuThin5,gpuMinimax5,gpuMirror5,gpuBox5,gpuEngine5,gpuClear,box5,clear'
    : confirm
    ? 'gpuProject5,gpuCopy5,gpuCenter5,gpuQuad5,gpuDirect5,gpuBox5,gpuEngine5,gpuClear,box5,clear'
    : blend
    ? 'gpuProject5,gpuCopy5,gpuCenter5,gpuQuad5,gpuMinimax5,gpuBox5,gpuEngine5,gpuClear,box5,engine5,project5,clear'
    : mobile
    ? 'box5,engine5,mid5,clear,gpuBox5,gpuEngine5,gpuClear'
    : smooth
    ? 'box5,pan5,linear5,mid5,engine5,clear'
    : pan
    ? 'box5,pan5,minimax5,engine5,enginePan5,clear'
    : density
    ? 'box5,mass5,minimax5,engine5,engineGate5,clear'
    : updates
    ? 'box5,cache5,gate5,adaptive5,engine5,engineGate5,clear'
    : minimax
    ? 'minimax5,tap5,shuffle5,box5,engine5,clear'
    : panel
    ? 'box5,boxRegion5,shuffle5,shuffleRegion5,engine5,clear'
    : speed
    ? 'shuffle5,tap5,eight5,sparse5,box5,engine5,engineShuffle5,clear'
    : overlap
    ? 'motion5,box5,tent5,clear'
    : families
    ? 'box5,gauss5,engine5,box7,engine7,fit5'
    : material
    ? 'gpuBox5,box5,gpuBox7,gpuBoxGrid,boxGrid,gpuSparse5,gpuClear,clear'
    : bilinear
    ? 'fit5,box5,log7,box7,grid,boxGrid,sparse5,clear'
    : 'fit4,log5,fit5,log7,fit7,sparse5,grid,clear';
HyperBlurAtlasPipeline makeContinuous(String method) {
  if (updates &&
      const ['cache5', 'adaptive5', 'gate5', 'mass5'].contains(method))
    return makeContinuous('box5');
  if (method.endsWith('Region5')) {
    return makeContinuous(method.replaceFirst('Region', ''));
  }
  final pattern = switch (method) {
    'minimax5' => HyperBlurSparsePattern.minimax,
    'tap5' => HyperBlurSparsePattern.spectral,
    'shuffle5' || 'engineShuffle5' => HyperBlurSparsePattern.shuffled,
    'eight5' => HyperBlurSparsePattern.eight,
    _ => null,
  };
  if (pattern != null)
    return HyperBlurAtlasPipeline.experimental(pattern: pattern);
  final n = int.parse(method.substring(method.length - 1));
  if (method.startsWith('log') || method == 'box7') {
    return HyperBlurAtlasPipeline(
      [
        for (int k = 0; k < n; k++)
          k == n - 1 ? 104.0 : 48 * math.pow(104 / 48, k / (n - 1)).toDouble(),
      ],
      dense: true,
      bilinearReduction: method == 'box7',
    );
  }
  return HyperBlurAtlasPipeline.continuous(
    levels: n,
    dense: method != 'sparse5',
    bilinearReduction: method == 'box5' || method == 'gauss5',
    truncatedGaussian: method == 'gauss5',
    overlap: switch (method) {
      'tent5' => HyperBlurOverlap.tent,
      'motion5' => HyperBlurOverlap.fitted,
      _ => HyperBlurOverlap.none,
    },
  );
}

const paired = families || bool.fromEnvironment('HB_PAIRED');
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
  final int offset, extra;
  void Function(Canvas)? background;
  int? viewportHeight;
  int get height => viewportHeight ?? full.height;
  Frame(this.full, this.atlas, this.small, [this.offset = 0, this.extra = 0]);
  void dispose() {
    full.dispose();
    atlas?.dispose();
    small?.dispose();
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (onPhone) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }
  if (live) liveGlass = (await HyperBlurDropPainter.create())!;
  if (material) liquid = await ui.FragmentProgram.fromAsset('material.frag');
  pattern = await ui.FragmentProgram.fromAsset('probe.frag');
  light = await ui.FragmentProgram.fromAsset('light.frag');
  await HyperBlurShaders.warmUp(strict: true);
  scenes = await ui.FragmentProgram.fromAsset('scenes.frag');
  await Future<void>.delayed(const Duration(milliseconds: 700));
  runApp(
    const Directionality(
      textDirection: TextDirection.ltr,
      child: widgetStudy ? WidgetStudy() : FocusStudy(),
    ),
  );
}

class FocusStudy extends StatefulWidget {
  const FocusStudy({super.key});
  @override
  State<FocusStudy> createState() => _FocusState();
}

class _FocusState extends State<FocusStudy>
    with SingleTickerProviderStateMixin {
  final shaders = List.generate(
    material ? 50 : 0,
    (_) => liquid.fragmentShader(),
  );
  late final edits = Edits();
  List<Object> editChecks = [];
  final generator = scenes.fragmentShader();
  Wipe? wipe;
  Feed? cards;
  double selectedHz = 0, observedHz = 0;
  ui.Image? world;
  HyperBlurAtlas? worldAtlas;
  final stages = <int, List<int>>{};
  final watch = Stopwatch();
  int heat = -1;
  Future<void> thermal() async {
    if ((mobile || blend || feed) && onPhone) {
      heat = (await channel.invokeMethod<int>('thermal'))!;
      if ((blend || feed) && Platform.isAndroid)
        observedHz = (await channel.invokeMethod<double>('rate'))!;
    }
  }

  final diagnostic = pattern.fragmentShader();
  final lamps = List.generate(8, (_) => light.fragmentShader());
  bool checker = false;
  final checks = <String, List<Object>>{};
  final textures = <String, List<Object>>{};
  final poseChecks = <String, Object>{};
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
        (feed
            ? '108'
            : confirm
            ? '240'
            : blend
            ? '180'
            : mobile
            ? '100'
            : updates
            ? '132'
            : continuous && !families
            ? '240'
            : paired
            ? '200'
            : extended
            ? '450'
            : '100'),
  );
  final methods =
      (env['HB_METHODS'] ??
              (continuous
                  ? movingMethods
                  : paired || extended
                  ? 'atlas,dense,engine,grid,small'
                  : stress
                  ? 'atlas,dense,engine,small'
                  : 'atlas,strips,dense,engine,backdrop,small'))
          .split(',');
  final counts =
      (env['HB_COUNTS'] ??
              ((stress || extended || paired || continuous) ? '8' : '1,8'))
          .split(',')
          .map(int.parse)
          .toList();
  int get repeats => int.parse(
    env['HB_REPEAT'] ??
        (confirm
            ? '5'
            : paired
            ? '4'
            : onPhone && !extended && !continuous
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
        if (onPhone)
          await channel.invokeMethod('done', jsonEncode({'error': '$e'}));
      });
    });
  }

  Future<void> begin() async {
    if (continuous &&
        (counts.length != 1 ||
            counts.single != 8 ||
            methods.any((m) => !movingMethods.split(',').contains(m)))) {
      throw StateError('Use --counts 8 and methods from $movingMethods');
    }
    if (!continuous && methods.any((m) => m.startsWith('gpu'))) {
      throw StateError('Build the material experiment first');
    }
    final view = View.of(context);
    dpr = view.devicePixelRatio;
    fixed = view.physicalSize;
    if (Platform.isIOS && fixed.width <= fixed.height) {
      throw StateError('Expected landscape on iPhone, got $fixed');
    }
    if (!onPhone &&
        mode != 'play' &&
        fixed.width != double.parse(env['HB_WIDTH'] ?? '1920')) {
      throw StateError('Unexpected size $fixed');
    }
    if (feed) {
      if (onPhone)
        selectedHz = (await channel.invokeMethod<double>('fastest'))!;
      cards = Feed(fixed.width.toInt(), fixed.height.toInt());
      await cards!.prepare();
      if (mode == 'bench') {
        await cards!.check();
        await thermal();
      }
    }
    if (blend) {
      if (onPhone)
        selectedHz = (await channel.invokeMethod<double>('fastest'))!;
      wipe = Wipe(fixed.width.toInt(), fixed.height.toInt());
      await wipe!.prepare();
      if (mode == 'bench') {
        await wipe!.check(0);
        await wipe!.check(2);
        final stressTest = Wipe(643, 359);
        await stressTest.prepare(stress: true);
        await stressTest.check(1);
        wipe!.info['stress'] = stressTest.info;
        stressTest.dispose();
        if (confirm) {
          await wipe!.check(0, adjacent: true);
          final narrow = Wipe(643, 359);
          await narrow.prepare(stress: true, fine: true);
          await narrow.check(1, adjacent: true);
          wipe!.info['fine'] = narrow.info;
          narrow.dispose();
        }
        await thermal();
      }
    }
    if (mode == 'bench') {
      probe = true;
      for (final m in methods) {
        current = (method: m, count: 8);
        if (pathMethod(m) == 'clear') continue;
        await calibrate(m);
        if (!stress && (!paired || families)) await checkTexture(m);
        if (minimax) {
          checker = true;
          await checkTexture(m);
          checker = false;
        }
        shift = 0;
        if (overlap) await checkTracking(m);
      }
      probe = false;
      if (families) calibrated['clear'] = List.of(strengths);
      if (updates && !mobile)
        editChecks = pan
            ? await edits.checkPan(fixed)
            : await edits.check(fixed);
      if (updates ||
          speed ||
          overlap ||
          families ||
          (material &&
              methods.contains('clear') &&
              methods.contains('gpuClear'))) {
        await checkPose();
        if (live) await checkLive();
      }
      final rng = math.Random(
        joined
            ? 9871
            : confirm
            ? 17404
            : 4821,
      );
      for (int i = 0; i < repeats; i++) {
        final round = [
          for (final load
              in (joined
                  ? [18, 19, 20]
                  : live
                  ? [18, 19]
                  : feed
                  ? [16, 17, 18]
                  : mobile
                  ? [12, 13, 14, 15]
                  : smooth
                  ? [7, 9]
                  : pan
                  ? [6, 7, 8]
                  : density
                  ? [4, 5]
                  : updates
                  ? [1, 2, 3]
                  : stress
                  ? [0, 2, 4, 8]
                  : [0]))
            for (final m in methods)
              for (final n in counts)
                if ((!live || includeLive(load, m)) &&
                    !(mobile && (load == 14 || load == 15) && m == 'mid5'))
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
      if (mobile) {
        final w = fixed.width.toInt(), h = fixed.height.toInt();
        generator
          ..setFloat(0, w.toDouble())
          ..setFloat(1, h.toDouble())
          ..setFloat(2, 0)
          ..setFloat(3, 0)
          ..setFloat(4, 0)
          ..setFloat(5, 0);
        world = render(
          w + 384,
          h,
          (c) => c.drawRect(
            Rect.fromLTWH(0, 0, w + 384.0, h.toDouble()),
            Paint()..shader = generator,
          ),
        );
        await world!.toByteData();
        await thermal();
      }
      if (feed) cards!.reset();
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

  // Check that the effect actually covers the moving shapes. The calibration
  // strips alone would miss a broken pose transform or an invisible mask.
  int auditStep = 0;
  final drawChecks = <Object>[];
  Future<void> checkLive() async {
    active = true;
    Future<ByteData> pixels(String method) async {
      current = (method: method, count: 8);
      setState(() {});
      await SchedulerBinding.instance.endOfFrame;
      final image =
          await (key.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: dpr);
      final bytes = (await image.toByteData())!;
      if (image.width != fixed.width || image.height != fixed.height)
        throw StateError('Wrong output dimensions');
      image.dispose();
      return bytes;
    }

    for (final step in [0, 13, 30, 79, 158]) {
      auditStep = step;
      time = step / 60;
      final ref = await pixels('gpuBox5');
      final open = await pixels('gpuOpen5');
      final row = <String, Object>{'step': step};
      for (final method in [
        'gpuBound5',
        'gpuFused5',
        if (joined) 'gpuJoined5',
        'gpuQuick5',
        'gpuEngineBound5',
      ]) {
        final image = await pixels(method);
        final baseline = method == 'gpuBound5' ? open : ref;
        int max = 0, sum = 0, large = 0;
        for (int i = 0; i < image.lengthInBytes; i++) {
          if (i % 4 == 3) continue;
          final v = (image.getUint8(i) - baseline.getUint8(i)).abs();
          if (v > max) max = v;
          if (v > 4) large++;
          sum += v;
        }
        row[method] = [max, sum, large, image.lengthInBytes ~/ 4 * 3];
      }
      drawChecks.add(row);
    }
    auditStep = 0;
    active = false;
    first = -1;
    time = 0;
    minRings = 101;
    maxRings = 0;
  }

  Future<void> checkPose() async {
    time = 1.5;
    active = true;
    Future<List<int>> sample(String method) async {
      current = (method: method, count: 8);
      setState(() {});
      await SchedulerBinding.instance.endOfFrame;
      final image =
          await (key.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: dpr);
      final bytes = (await image.toByteData())!;
      final w = image.width, h = image.height;
      image.dispose();
      if (w != fixed.width || h != fixed.height) throw StateError('Pose size');
      return [
        for (
          int y = panel ? h * 7 ~/ 8 : h ~/ 8;
          y < (panel ? h : h * 7 ~/ 8);
          y += 6
        )
          for (int x = 3; x < w; x += 6)
            for (int c = 0; c < 3; c++) bytes.getUint8(4 * (w * y + x) + c),
      ];
    }

    final clear = await sample('clear'),
        gpuClear = material ? await sample('gpuClear') : clear;
    if (methods.contains('box5')) {
      final reference = await sample('box5');
      final shuffled = panel ? await sample('shuffle5') : null;
      for (final m in methods) {
        if (pathMethod(m) == 'clear') continue;
        final row = await sample(m);
        final off = m.startsWith('gpu') ? gpuClear : clear;
        int common = 0, union = 0, changed = 0, error = 0;
        for (int i = 0; i < row.length; i += 3) {
          int delta = 0, refDelta = 0;
          for (int j = i; j < i + 3; j++) {
            delta += (row[j] - off[j]).abs();
            refDelta += (reference[j] - clear[j]).abs();
            error += (reference[j] - row[j]).abs();
          }
          if (delta > 24) changed++;
          if (delta > 24 || refDelta > 24) union++;
          if (delta > 24 && refDelta > 24) common++;
        }
        poseChecks[m] = {
          if (panel && m.endsWith('Region5'))
            'cropPeak': Iterable<int>.generate(
              row.length,
              (i) =>
                  (row[i] - (m == 'boxRegion5' ? reference[i] : shuffled![i]))
                      .abs(),
            ).reduce(math.max),
          'pixels': row.length ~/ 3,
          'changed': changed,
          'intersection': common,
          'union': union,
          'rgbError': error,
        };
      }
    }
    debugPrintSynchronously('FOCUS pose $poseChecks');
    time = 0;
    first = -1;
    minRings = 101;
    maxRings = 0;
    active = false;
  }

  Future<void> calibrate(String m) async {
    final best = List.filled(8, 1e9);
    final radii = calibrated[m]!;
    final chosen = List.of(radii);
    final atlas =
        (continuous && m != 'grid' && pathMethod(m) != 'boxGrid') ||
        m == 'atlas' ||
        m == 'dense' ||
        m == 'strips';
    // Some devices need a wider engine setting. Keep the atlas coordinates
    // fixed. Select one multiplier for all knots by worst probe error.
    final tune =
        (updates || speed || families || blend || feed) &&
        ((mobile || blend || feed) ? pathMethod(m) : m).startsWith('engine');
    final steps = tune
        ? 13
        : atlas
        ? 1
        : 4;
    double smallest = double.infinity;
    for (int step = 0; step <= steps; step++) {
      if (tune) {
        for (int i = 0; i < 8; i++) {
          radii[i] = strengths[i] * (1 + step * .025);
        }
      }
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
        if (!tune && error < best[k]) {
          best[k] = error;
          chosen[k] = radii[k];
        }
        if (step != steps && !atlas && error > 3) {
          radii[k] = (radii[k] * goal / width).clamp(16.0, 256.0);
        }
      }
      if (tune) {
        final worst = [
          for (int i = 0; i < 8; i++)
            (widths[i] / (2.5631 * strengths[i]) - 1).abs(),
        ].reduce(math.max);
        if (worst < smallest) {
          smallest = worst;
          chosen.setAll(0, before);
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

  // Vertical binary bars generated by benchmarks/scale/overlap.py.
  // Compare the same point following each translation, at sigma 48.
  final tracking = <String, List<List<int>>>{};
  List<int>? trackBars;
  Future<void> checkTracking(String m) async {
    final results = tracking[m] = [];
    for (final (x, step, bars) in trackingCases) {
      trackBars = bars;
      final pair = <int>[];
      for (final dx in [0, step]) {
        shift = dx;
        setState(() {});
        await SchedulerBinding.instance.endOfFrame;
        final img =
            await (key.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
                .toImage(pixelRatio: dpr);
        final bytes = (await img.toByteData())!;
        final off =
            (img.height ~/ 16) * img.width + (img.width ~/ 64) * 32 + x + dx;
        pair.add(bytes.getUint8(off * 4));
        img.dispose();
      }
      results.add(pair);
    }
    trackBars = null;
    shift = 0;
    debugPrintSynchronously('FOCUS tracking $m $results');
  }

  Future<void> checkTexture(String m) async {
    final rows = (checker ? checks : textures)[m] = [];
    final prior = List.filled(8 * 256 * 8, 0);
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
        int g = 0, b = 0, n = 0, delta = 0;
        for (int y = mid - 4; y < mid + 4; y++) {
          for (int x = w ~/ 2 - 128; x < w ~/ 2 + 128; x++) {
            final off = (y * w + x) * 4;
            g += data.getUint8(off + 1);
            if (checker) {
              final p = data.getUint8(off + 4 * shift + 1);
              final i = k * 2048 + n;
              if (shift > 0) delta += (prior[i] - p) * (prior[i] - p);
              prior[i] = p;
            }
            b += data.getUint8(off + 2);
            n++;
          }
        }
        bars.add([g / n, b / n, if (checker) delta / n]);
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
      'HB_DONE ${jsonEncode({'folder': folder!.path, 'width': fixed.width, 'height': fixed.height, 'sourceWidth': frame!.full.width, 'sourceHeight': frame!.height, 'framesUs': stamps..sort(), 'minRings': minRings, 'maxRings': maxRings, if (density || pan) 'reused': edits.reused, if (density || pan) 'worst': edits.worst})}',
    );
  }

  void onTimings(List<ui.FrameTiming> frames) {
    if (first < 0 || finished) return;
    log.addAll(frames.where((f) => f.frameNumber >= first));
    if (log.length < samples + 24) return;
    final measured = log.skip(24).take(samples);
    final row = {
      'method': current.method,
      if (mobile) 'cost': [for (final f in measured) stages[f.frameNumber]],
      if (mobile || blend || feed) 'thermal': heat,
      if ((blend || feed) && Platform.isAndroid) 'observedHz': observedHz,
      if (blend || feed) 'reportedHz': refresh,
      if (mobile) 'viewport': [fixed.width, fixed.height],
      if (continuous) 'bank': frame!.atlas?.sigmas ?? const <double>[],
      if (continuous) 'continuous': true,
      if (panel) 'rows': (frame!.atlas?.image.height ?? 0) ~/ 5,
      if (speed || density || pan)
        'pattern': passes[current]?.usedSparsePattern?.name,
      if (updates)
        'actions': [for (final f in measured) edits.actions[f.frameNumber]],
      if (bilinear)
        'linear':
            (pan && (edits.transport(current.method) != null)
                ? edits.transport(current.method)!.usedBilinearReduction
                : updates
                ? edits.method(current.method)?.usedBilinearReduction
                : null) ??
            passes[current]?.usedBilinearReduction ??
            false,
      if (paired) 'enabled': enabled[trial],
      'lights': loads[trial],
      'count': current.count,
      'minRings': minRings,
      'maxRings': maxRings,
      'first': first,
      'width': frame!.full.width,
      'height': frame!.height,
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
        'os': Platform.operatingSystem,
        'osVersion': Platform.operatingSystemVersion,
        'refresh': refresh,
        'calibration': calibration,
        'textures': textures,
        if (minimax) 'checks': checks,
        if (updates) 'edits': editChecks,
        if (feed)
          'feed': {
            'quality': cards!.info,
            if (Platform.isIOS)
              'maximumHz': selectedHz
            else
              'requestedHz': selectedHz,
          },
        if (blend) 'blend': {...wipe!.info, 'requestedHz': selectedHz},
        if (updates || speed || material || families || overlap)
          'pose': poseChecks,
        if (overlap) 'tracking': tracking,
        if (live) 'drawChecks': drawChecks,
        'samples': samples,
        'runs': measurements,
      });
      if (onPhone) {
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
      if (updates) edits.reset();
      if (blend || feed) thermal();
      if (feed) cards!.reset();
      if (mobile) {
        stages.clear();
        worldAtlas?.dispose();
        worldAtlas = null;
        thermal();
      }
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
    final studying =
        updates && !probe && mode == 'bench' && trial < loads.length;
    final scene = studying
        ? loads[trial]
        : density && mode != 'bench'
        ? 4
        : 3;
    final index = studying ? edits.step++ : 0;
    final number = View.of(context).platformDispatcher.frameData.frameNumber;
    if (studying)
      edits.actions[number] = current.method == 'clear' ? 'off' : 'full';
    generator
      ..setFloat(0, w.toDouble())
      ..setFloat(1, h.toDouble())
      ..setFloat(2, scene == 3 ? time : 0)
      ..setFloat(3, 0);
    final panning = pan && (studying || mode != 'bench');
    final move = edits.motion(panning, mobile ? 6 : scene, index, time, w);
    final doc = mobile && studying && scene >= 14;
    final retain = doc && scene == 15;
    final offset = doc ? move.x : 0, extra = doc ? 384 : 0;
    final version = pathMethod(current.method);
    if (retain && worldAtlas != null) {
      final a = worldAtlas!;
      edits.actions[number] = 'reuse';
      return Frame(
        world!.clone(),
        HyperBlurAtlas.fromGuardedImage(
          a.image.clone(),
          sourceWidth: w + extra,
          sourceHeight: h,
          sigmas: a.sigmas,
        ),
        null,
        offset,
        extra,
      );
    }
    if (pan) {
      generator
        ..setFloat(2, 0)
        ..setFloat(4, move.x.toDouble())
        ..setFloat(5, move.y.toDouble());
    }
    final load = live && trial < loads.length ? loads[trial] : 18;
    final step = live && !probe
        ? (trial < loads.length ? cards!.tick++ : auditStep)
        : 0;
    final whole = live && !probe && load >= 19;
    final flatten =
        live && !probe && !whole && liveFlatMethods.contains(current.method);
    if (whole) {
      generator
        ..setFloat(2, step / 60)
        ..setFloat(3, ((step ~/ 45) % 3).toDouble());
    }
    if (flatten && version != 'engineBound5') {
      final pipeline = version == 'joined5'
          ? cards!.combined
          : version == 'quick5'
          ? cards!.sparse
          : cards!.dense;
      final fresh = HyperBlurLiveFrame.record(
        pipeline,
        width: w,
        height: h,
        paint: (c) => cards!.update(step, 18, target: c),
      );
      return Frame(fresh.background, fresh.atlas, null);
    }
    final list = feed && !probe && !whole && !flatten ? cards : null;
    if (list != null) {
      final measured = mode == 'bench' && trial < loads.length;
      list.update(
        live
            ? step
            : measured
            ? list.tick++
            : (time * 60).floor(),
        live
            ? load
            : measured
            ? loads[trial]
            : 17,
      );
      if (const [
        'strip5',
        'all5',
        'rows5',
        'copy5',
        'thin5',
        'clear',
      ].contains(version)) {
        final a = switch (version) {
          'clear' => null,
          'all5' || 'strip5' => list.filter(list.pieces(version == 'all5')),
          'thin5' => list.filter(list.thin()),
          _ => list.filter(list.profiles()),
        };
        final capture = version == 'copy5';
        final result = Frame(
          capture ? list.capture() : list.visible.first.image.clone(),
          a,
          null,
        )..viewportHeight = h;
        if (!capture) result.background = list.draw;
        return result;
      }
    }
    final transition = blend && !probe ? wipe : null;
    final field = transition?.mask(time, 0);
    if (transition != null &&
        const [
          'project5',
          'direct5',
          'copy5',
          'center5',
          'quad5',
          'clear',
        ].contains(version)) {
      final capture = version == 'copy5';
      final atlas = switch (version) {
        'clear' => null,
        'direct5' => transition.filter(transition.sparse(field!)),
        'center5' || 'quad5' => transition.filter(
          transition.coarse(field!, version == 'quad5'),
        ),
        _ => transition.pair.update(field!),
      };
      final result = Frame(
        capture ? transition.capture(field!) : transition.a.clone(),
        atlas,
        field,
      );
      if (!capture)
        result.background = (c) => transition.pair.drawBackground(c, field!);
      return result;
    }
    final image = flatten
        ? render(w, h, (c) => cards!.update(step, 18, target: c))
        : list != null
        ? list.capture()
        : transition != null
        ? transition.capture(field!)
        : doc
        ? world!.clone()
        : render(w, h, (c) {
            if (mobile && studying && scene == 13) {
              c.drawImage(
                world!,
                Offset(-move.x.toDouble(), 0),
                Paint()..filterQuality = FilterQuality.none,
              );
            } else if (probe && trackBars != null) {
              c.drawColor(const Color(0xff000000), BlendMode.src);
              final bars = trackBars!;
              final paint = Paint()
                ..color = const Color(0xffffffff)
                ..isAntiAlias = false;
              final origin = (w ~/ 64) * 32.0 + shift;
              for (int i = 0; i < bars.length; i += 2) {
                c.drawRect(
                  Rect.fromLTRB(
                    origin + bars[i],
                    0,
                    origin + bars[i + 1],
                    h.toDouble(),
                  ),
                  paint,
                );
              }
            } else if (probe) {
              diagnostic
                ..setFloat(0, w.toDouble())
                ..setFloat(1, shift.toDouble())
                ..setFloat(2, checker ? 1 : 0);
              c.drawRect(Offset.zero & size, Paint()..shader = diagnostic);
            } else if (whole && load == 20) {
              // A new texture with low source-generation cost. All methods
              // pay for this draw, with the same step-indexed changes.
              final phase = step * .09;
              final paint = Paint()
                ..shader = ui.Gradient.linear(
                  Offset.zero,
                  size.bottomRight(Offset.zero),
                  [
                    Color.lerp(
                      const Color(0xff261664),
                      const Color(0xffcf3535),
                      .5 + .5 * math.sin(phase),
                    )!,
                    Color.lerp(
                      const Color(0xff3a909f),
                      const Color(0xffde6d2f),
                      .5 + .5 * math.cos(phase),
                    )!,
                  ],
                );
              c.drawRect(Offset.zero & size, paint);
              paint.shader = null;
              for (int k = 0; k < 16; k++) {
                paint.color = Color.fromARGB(
                  215,
                  (step * 3 + 61 * k) % 256,
                  (117 * k + step * 7) % 256,
                  (k * 91 + step * 5) % 256,
                );
                final x = ((k * 191 + step * (3 + k)) % (w + 200)) - 100.0;
                final y = h * (.5 + .39 * math.cos(phase + k * 1.3));
                c.drawRect(
                  Rect.fromCenter(
                    center: Offset(x, y),
                    width: k % 4 == 0 ? 1 : 135,
                    height: h * .35,
                  ),
                  paint,
                );
              }
            } else {
              c.drawRect(Offset.zero & size, Paint()..shader = generator);
              if (!pan && (studying || scene == 4))
                edits.paint(
                  c,
                  size,
                  scene,
                  studying ? index : (time * 60).floor(),
                );
            }
          });
    field?.dispose();
    if (feed &&
        (version == 'mirror5' ||
            (probe &&
                [
                  'strip5',
                  'all5',
                  'rows5',
                  'thin5',
                  'copy5',
                ].contains(version)))) {
      final list = cards!;
      ui.Image grid;
      if (version == 'mirror5') {
        grid = list.stream.mirror(image);
      } else if (version == 'all5' || version == 'strip5') {
        grid = list.stream.strips([image], height: h, dense: version == 'all5');
      } else if (version == 'thin5') {
        list.visible.add(Entry(image));
        list.skip = 0;
        grid = list.thin();
        list.visible.clear();
      } else {
        final p = list.stream.profile(image);
        grid = list.stream.stack([p], height: h);
        p.dispose();
      }
      return Frame(image, list.filter(grid), null);
    }
    if (probe && version == 'joined5') {
      return Frame(image, cards!.combined.processImage(image)!, null);
    }
    if (whole &&
        (version == 'joined5' ||
            version == 'bound5' ||
            version == 'quick5' ||
            version == 'open5')) {
      final fresh = HyperBlurLiveFrame.fromImage(
        version == 'joined5'
            ? cards!.combined
            : version == 'quick5'
            ? cards!.sparse
            : cards!.dense,
        image,
      );
      image.dispose();
      return Frame(fresh.background, fresh.atlas, null);
    }
    final variant = switch (version) {
      'joined5' || 'flat5' || 'fused5' || 'open5' || 'bound5' => 'box5',
      'quick5' => 'minimax5',
      'engineBound5' => 'engine5',
      'direct5' || 'project5' || 'copy5' || 'center5' || 'quad5' => 'box5',
      'engineGate5' || 'enginePan5' => 'engine5',
      'pan5' || 'linear5' || 'mid5' => 'box5',
      _ => version,
    };
    void trackPan() {
      final cache = edits.transport(current.method)!;
      final reuse = !cache.reusedRegion.isEmpty;
      if (studying)
        edits.actions[number] = !reuse
            ? 'full'
            : cache.lastBound == 0
            ? 'aligned'
            : 'bounded';
      if (mode == 'record') {
        if (reuse) edits.reused++;
        edits.worst = math.max(edits.worst, cache.lastBound);
      }
    }

    if (panning &&
        current.method != 'enginePan5' &&
        edits.transport(current.method) != null) {
      final a = edits
          .transport(current.method)!
          .update(image, dx: move.dx, dy: move.dy)!;
      trackPan();
      return Frame(image, a, null);
    }
    if (studying || (density && mode != 'bench' && variant == 'mass5')) {
      final r = edits.region(size, scene, index);
      final cache = edits.method(variant);
      if (cache != null) {
        final a = density
            ? cache.updateRegions(image, edits.dots(size, scene))!
            : cache.update(image, damage: r)!;
        if (studying) edits.actions[number] = cache.lastUpdate!.name;
        if (mode == 'record') {
          if (cache.lastUpdate == HyperBlurUpdate.reuse) edits.reused++;
          edits.worst = math.max(edits.worst, cache.pendingBound);
        }
        return Frame(image, a, null);
      }
      // Grant the engine the identical skip schedule for these known
      // scenes without charging it for evaluating a certificate.
      if (current.method == 'engineGate5' &&
          edits.prior != null &&
          (density ? scene == 4 : r.width == 10)) {
        edits.actions[number] = 'reuse';
        return Frame(
          image,
          HyperBlurAtlas.fromGuardedImage(
            edits.prior!.clone(),
            sourceWidth: w,
            sourceHeight: h,
            sigmas: passes[current]!.sigmas,
          ),
          null,
        );
      }
    }
    if (!blurOn || variant == 'clear') {
      if (studying) edits.actions[number] = 'off';
      return Frame(image, null, null, offset, extra);
    }
    HyperBlurAtlas? atlas;
    ui.Image? small;
    final matched =
        variant == 'engineShuffle5' ||
        variant == 'engine5' ||
        variant == 'engine7';
    final grid = matched || variant == 'grid' || variant == 'boxGrid';
    if (continuous && !grid) {
      final p = passes.putIfAbsent(current, () => makeContinuous(variant));
      atlas = panel && !probe && variant.endsWith('Region5')
          ? p.processRegion(
              image,
              Rect.fromLTRB(0, size.height * 7 / 8, size.width, size.height),
            )!
          : p.processImage(image)!;
    } else if (variant == 'atlas' ||
        variant == 'dense' ||
        variant == 'strips') {
      final p = passes.putIfAbsent(
        current,
        () => HyperBlurAtlasPipeline(levels, dense: variant == 'dense'),
      );
      atlas = p.processImage(image)!;
    } else if (grid) {
      // Match the atlas input before replacing the residual with image filters.
      final p = passes.putIfAbsent(
        current,
        () => matched
            ? makeContinuous(
                variant == 'engineShuffle5'
                    ? variant
                    : variant == 'engine5'
                    ? 'box5'
                    : 'box7',
              )
            : HyperBlurAtlasPipeline(
                strengths,
                dense: true,
                bilinearReduction: variant == 'boxGrid',
              ),
      );
      if (matched) {
        final factor = levels.first / strengths.first;
        levels = factor == 1
            ? p.sigmas
            : [for (final s in p.sigmas) s * factor];
      }
      final history = panning && current.method == 'enginePan5';
      final reduced = history
          ? edits.panCache.reduceImage(image, dx: move.dx, dy: move.dy)!
          : p.reduceImage(image)!;
      if (history) trackPan();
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
    } else if (variant == 'small') {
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
    if (continuous && grid) {
      atlas = HyperBlurAtlas.fromGuardedImage(
        small!,
        sourceWidth: w + extra,
        sourceHeight: h,
        sigmas: matched ? passes[current]!.sigmas : strengths,
      );
      small = null;
    }
    if (studying && current.method == 'engineGate5') {
      edits.prior?.dispose();
      edits.prior = atlas!.image.clone();
    }
    if (retain) {
      worldAtlas = HyperBlurAtlas.fromGuardedImage(
        atlas!.image.clone(),
        sourceWidth: w + extra,
        sourceHeight: h,
        sigmas: atlas.sigmas,
      );
    }
    return Frame(image, atlas, small, offset, extra);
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
    if (mobile)
      watch
        ..reset()
        ..start();
    final f = source(dimensions, radii);
    final made = mobile ? watch.elapsedMicroseconds : 0;
    frame = f;
    if (old != null)
      SchedulerBinding.instance.addPostFrameCallback((_) {
        old.dispose();
      });
    if (active && first < 0)
      first = view.platformDispatcher.frameData.frameNumber;
    final shapes = Islands(
      current.count,
      time,
      size,
      touch,
      probe: probe,
      analytic: current.method.startsWith('gpu'),
      package: live && liveGlassMethods.contains(current.method),
    );
    if (mobile && active)
      stages[view.platformDispatcher.frameData.frameNumber] = [
        made,
        watch.elapsedMicroseconds - made,
        f.offset,
      ];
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
              shaders,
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
    if (live) liveGlass.dispose();
    cards?.combined.dispose();
    if (updates) edits.dispose();
    wipe?.dispose();
    world?.dispose();
    worldAtlas?.dispose();
    for (final p in passes.values) {
      p.dispose();
    }
    frame?.dispose();

    diagnostic.dispose();
    for (final l in lamps) {
      l.dispose();
    }
    for (final shader in shaders) {
      shader.dispose();
    }
    generator.dispose();
    super.dispose();
  }
}
