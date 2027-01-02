// Native macOS profile app. Recording exports only this widget tree.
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

part 'surface.dart';

const tau = 2 * math.pi;
const titles = ['Liquid orbit', 'Photon tide', 'Alpine drift'];
const counts = [17, 40, 64];

enum Method { full, fitted, shared, individual }

const labels = [
  'HyperBlur   /   Full input',
  'HyperBlur   /   Full input + fitted',
  'Flutter   /   One shared filter',
  'Flutter   /   Separate filters',
];
final env = Platform.environment;
final purpose = env['HB_ACTION'] ?? 'play';
final rootKey = GlobalKey();
late final ui.FragmentProgram scenes;
int? minLoops, maxLoops;
Directory? output;
int pending = 0;
final saved = <int>[];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (purpose != 'play') {
    FlutterError.onError = (details) {
      debugPrintSynchronously('HB_FAILED ${details.exceptionAsString()}');
      exit(2);
    };
  }
  await HyperBlurShaders.warmUp(strict: true);
  scenes = await ui.FragmentProgram.fromAsset('scenes.frag');
  if (purpose == 'record') {
    output = await Directory.systemTemp.createTemp('glass_motion_');
  }
  final targetWidth = double.parse(env['HB_WIDTH'] ?? '1920');
  final view = WidgetsBinding.instance.platformDispatcher.views.single;
  for (var i = 0; i < 60 && view.physicalSize.width != targetWidth; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  if (purpose != 'play' && view.physicalSize.width != targetWidth) {
    debugPrintSynchronously(
      'HB_FAILED Unexpected window size ${view.physicalSize}',
    );
    exit(3);
  }
  runApp(
    const Directionality(textDirection: TextDirection.ltr, child: Showcase()),
  );
}

class Showcase extends StatefulWidget {
  const Showcase({super.key});
  @override
  State<Showcase> createState() => _ShowcaseState();
}

class _ShowcaseState extends State<Showcase>
    with SingleTickerProviderStateMixin {
  late final Ticker clock;
  final time = ValueNotifier<double>(0);
  late final List<(int, Method)> cases;
  int index = 0;
  final log = <ui.FrameTiming>[];
  final seconds = int.parse(env['HB_SECONDS'] ?? '8');
  bool finished = false;
  Offset? target;
  double start = 0;
  final generator = scenes.fragmentShader();
  final pipeline = HyperBlurPipeline();
  ui.Image? current;
  HyperBlurCoarseField? field;

  // All four methods receive the exact image that is also drawn on screen.
  void renderInput(Size size, double t, int scene, Method method) {
    final width = size.width.round(), height = size.height.round();
    generator
      ..setFloat(0, width.toDouble())
      ..setFloat(1, height.toDouble())
      ..setFloat(2, t)
      ..setFloat(3, scene.toDouble());
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(Offset.zero & size, Paint()..shader = generator);
    final picture = recorder.endRecording();
    final oldImage = current, oldField = field;
    final image = picture.toImageSync(width, height);
    picture.dispose();
    if (image.width != width || image.height != height)
      throw StateError('Invalid source resolution');
    current = image;
    field = null;
    if (method == Method.full || method == Method.fitted) {
      field = pipeline.processImage(
        image,
        sigma: 64,
        linearLight: false,
        preserveEdges: true,
        sampling: HyperBlurSampling.spectral,
        reconstruction: method == Method.full
            ? HyperBlurReconstruction.cubic
            : HyperBlurReconstruction.fitted,
      );
      if (field == null || field!.sourceSize != size)
        throw StateError('Invalid blur source');
    }
    SchedulerBinding.instance.addPostFrameCallback((_) {
      oldField?.dispose();
      oldImage?.dispose();
    });
  }

  @override
  void initState() {
    super.initState();
    if (purpose == 'bench') {
      cases = [
        for (int rep = 0; rep < 3; rep++)
          for (int i = 0; i < 3; i++)
            for (final m in Method.values) (i, m),
      ]..shuffle(math.Random(128));
      SchedulerBinding.instance.addTimingsCallback(timings);
    } else {
      cases = [
        (
          int.parse(env['HB_SCENE'] ?? '0'),
          Method.values.byName(env['HB_METHOD'] ?? 'full'),
        ),
      ];
    }
    clock = createTicker(tick)..start();
  }

  void timings(List<ui.FrameTiming> batch) {
    if (finished) return;
    log.addAll(batch);
    if (log.length < 100) return;
    final frames = log.skip(20).take(80);
    final view = View.of(context);
    final (scene, method) = cases[index];
    final row = {
      'scene': scene,
      'sourceWidth': current!.width,
      'sourceHeight': current!.height,
      'morph': true,
      'method': method.name,
      'width': view.physicalSize.width,
      'height': view.physicalSize.height,
      'dpr': view.devicePixelRatio,
      'vsyncUs': frames
          .map((f) => f.timestampInMicroseconds(ui.FramePhase.vsyncStart))
          .toList(),
      'uiUs': frames.map((f) => f.buildDuration.inMicroseconds).toList(),
      'rasterUs': frames.map((f) => f.rasterDuration.inMicroseconds).toList(),
    };
    debugPrintSynchronously('HB_RESULT ${jsonEncode(row)}');
    log.clear();
    if (index + 1 == cases.length) {
      finished = true;
      clock.stop();
      debugPrintSynchronously('HB_DONE');
    } else {
      start = time.value + start;
      setState(() => index++);
    }
  }

  void tick(Duration elapsed) {
    final t = elapsed.inMicroseconds / 1e6;
    if (purpose != 'record') {
      time.value = t - start;
      return;
    }
    final us = elapsed.inMicroseconds - 800000;
    time.value = us / 1e6;
    if (us < 0 || finished) return;
    if (us >= seconds * 1000000) {
      finished = true;
      clock.stop();
      finishRecording();
    } else if (pending < 3) {
      pending++;
      SchedulerBinding.instance.addPostFrameCallback((_) => capture(us));
    }
  }

  Future<void> capture(int us) async {
    final r =
        rootKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = r.toImageSync(pixelRatio: View.of(context).devicePixelRatio);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      await File(
        '${output!.path}/$us.rgba',
      ).writeAsBytes(data!.buffer.asUint8List());
      saved.add(us);
    } finally {
      image.dispose();
      pending--;
    }
  }

  Future<void> finishRecording() async {
    final view = View.of(context);
    while (pending > 0) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final row = {
      'folder': output!.path,
      'sourceWidth': current!.width,
      'sourceHeight': current!.height,
      'morph': true,
      'minLoops': minLoops,
      'maxLoops': maxLoops,
      'width': view.physicalSize.width,
      'height': view.physicalSize.height,
      'framesUs': saved..sort(),
    };
    debugPrintSynchronously('HB_CAPTURE ${jsonEncode(row)}');
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(timings);
    clock.dispose();
    time.dispose();
    generator.dispose();
    pipeline.dispose();
    field?.dispose();
    current?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (scene, method) = cases[index];
    final scale =
        View.of(context).physicalSize.width /
        View.of(context).devicePixelRatio /
        960;
    final sigma = 64 / View.of(context).devicePixelRatio;
    final size = View.of(context).physicalSize;
    final overlay = ValueListenableBuilder<double>(
      valueListenable: time,
      builder: (_, t, child) {
        renderInput(size, t, scene, method);
        final shapes = orbs(scene, t, target);
        final surface = Liquid(shapes, t);
        minLoops = math.min(minLoops ?? surface.loops, surface.loops);
        maxLoops = math.max(maxLoops ?? surface.loops, surface.loops);
        final filter = ui.ImageFilter.blur(
          sigmaX: sigma,
          sigmaY: sigma,
          tileMode: TileMode.clamp,
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            RawImage(
              image: current,
              fit: BoxFit.fill,
              filterQuality: FilterQuality.none,
            ),
            ClipPath(
              clipper: LiquidClip(surface, scale),
              child: field != null
                  ? HyperBlurImage.fromField(
                      field!,
                      child: const SizedBox.expand(),
                    )
                  : method == Method.shared
                  ? BackdropFilter(
                      filter: filter,
                      child: const SizedBox.expand(),
                    )
                  : Stack(
                      fit: StackFit.expand,
                      children: [
                        for (final rect in surface.influence)
                          Positioned.fromRect(
                            rect: Rect.fromLTRB(
                              rect.left * scale,
                              rect.top * scale,
                              rect.right * scale,
                              rect.bottom * scale,
                            ),
                            child: ClipRect(
                              child: BackdropFilter(
                                filter: filter,
                                child: const SizedBox.expand(),
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
            IgnorePointer(
              child: CustomPaint(
                painter: _Glass(scene, t, shapes, method, surface),
              ),
            ),
          ],
        );
      },
    );
    final content = RepaintBoundary(
      key: rootKey,
      child: KeyedSubtree(
        key: ValueKey((index, scene, method)),
        child: overlay,
      ),
    );
    if (purpose != 'play') return content;
    return Focus(
      autofocus: true,
      onKeyEvent: (_, e) {
        if (e is! KeyDownEvent) return KeyEventResult.ignored;
        final n = int.tryParse(e.logicalKey.keyLabel);
        if (n != null && n >= 1 && n <= 3) {
          setState(() => cases[0] = (n - 1, method));
        } else if (e.logicalKey == LogicalKeyboardKey.space) {
          setState(
            () => cases[0] = (scene, Method.values[(method.index + 1) % 4]),
          );
        } else {
          return KeyEventResult.ignored;
        }
        return KeyEventResult.handled;
      },
      child: MouseRegion(
        onHover: (e) => target = e.localPosition / scale,
        onExit: (_) => target = null,
        child: content,
      ),
    );
  }
}

typedef Orb = ({Offset center, double radius});
double hash(int i) => ((math.sin(i * 378.49 + 15.54) * 14751.5) % 1);
List<Orb> orbs(int scene, double t, Offset? target) {
  final result = <Orb>[];
  final a = t * tau / 8;
  for (int i = 0; i < counts[scene]; i++) {
    final p = hash(i), q = hash(i + 79), z = hash(i + 189);
    double x, y, r;
    if (i == 0) {
      x = 483 + 205 * math.sin(a);
      y = 267 + 86 * math.sin(2 * a + .4);
      r = [107.0, 74.0, 65.0][scene] * (1 + .05 * math.cos(3 * a));
    } else if (scene == 0) {
      final theta = i * 2.4 + a * (i.isEven ? 1 : -1);
      x = 480 + math.cos(theta) * (150 + 278 * p) + 32 * math.cos(a * 2 + i);
      y = 269 + math.sin(theta) * (82 + 125 * q) + 32 * math.sin(3 * a + i);
      r = 17 + 38 * z;
    } else if (scene == 1) {
      final phase = i / 39 * tau;
      x = 480 + 401 * math.cos(phase + a);
      y =
          274 +
          154 * math.sin(2 * phase + 3 * a + i % 2 * math.pi) +
          27 * math.cos(a + phase);
      r = 10 + 25 * (.5 + .5 * math.sin(phase + a)) + 4 * z;
    } else {
      x = 42 + 871 * p + 29 * math.sin(2 * a + 9 * q);
      y = (590 * q + 590 * t / 8) % 590 - 25;
      r = 7 + 28 * z * z;
    }
    result.add((
      center: i == 0 && target != null ? target : Offset(x, y),
      radius: r,
    ));
  }
  return result.reversed.toList();
}

class _Glass extends CustomPainter {
  _Glass(this.scene, this.time, this.shapes, this.method, this.surface);
  final Liquid surface;
  final int scene;
  final double time;
  final List<Orb> shapes;
  final Method method;

  void label(
    Canvas c,
    String s,
    double x,
    double y,
    double font, {
    bool right = false,
    Color color = Colors.white,
    double tracking = 0,
  }) {
    final p = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          color: color,
          fontSize: font,
          fontWeight: FontWeight.w600,
          fontFamily: 'Helvetica Neue',
          letterSpacing: tracking,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    p.paint(c, Offset(x - (right ? p.width : 0), y));
    p.dispose();
  }

  @override
  void paint(Canvas c, Size size) {
    c.scale(size.width / 960, size.height / 540);
    final ink = Paint();
    final dust = <Offset>[];
    for (final o in shapes) {
      final p = o.center, r = o.radius;
      for (int j = 0; j < (r > 55 ? 26 : 4); j++) {
        final a = tau * hash(j + 50) + time * math.pi / 4;
        final offset = Offset(
          math.cos(a) * r * .68 * hash(j),
          math.sin(a * 2) * r * .74 * hash(j + 12),
        );
        dust.add(p + offset);
      }
    }
    final liquid = surface;
    // Color, edge lighting, highlights and the blur all use this contour.
    c.drawPath(
      liquid.path,
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(80, 40),
          const Offset(840, 500),
          const [Color(0x5583e4ff), Color(0x19ffffff), Color(0x3892b8ff)],
          const [0, .45, 1],
        ),
    );
    final vertices = ui.Vertices(
      ui.VertexMode.triangles,
      liquid.points,
      colors: liquid.colors,
      indices: liquid.indices,
    );
    c.drawVertices(vertices, BlendMode.dst, Paint()..color = Colors.white);
    vertices.dispose();
    c.save();
    c.clipPath(liquid.path);
    final shine = Paint()
      ..color = const Color(0xacffffff)
      ..strokeCap = StrokeCap.round;
    for (final orb in shapes) {
      if (orb.radius < 28) continue;
      final p = orb.center + Offset(-.34 * orb.radius, -.45 * orb.radius);
      shine.strokeWidth = orb.radius * .046;
      c.drawArc(
        Rect.fromCircle(
          center: p + Offset(orb.radius * .19, orb.radius * .22),
          radius: orb.radius * .31,
        ),
        3.66 + .24 * math.sin(time * 1.57 + orb.center.dx * .02),
        .79,
        false,
        shine..style = PaintingStyle.stroke,
      );
      c.drawCircle(
        p + Offset(-orb.radius * .1, orb.radius * .16),
        orb.radius * .032,
        shine..style = PaintingStyle.fill,
      );
    }
    c.drawPoints(
      ui.PointMode.points,
      dust,
      Paint()
        ..color = const Color(0xacddffff)
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 1.7,
    );
    c.restore();
    ink
      ..color = Colors.white
      ..style = PaintingStyle.fill
      ..shader = ui.Gradient.linear(
        Offset.zero,
        const Offset(0, 540),
        const [
          Color(0xc9050a1e),
          Color(0x00050917),
          Color(0x00050917),
          Color(0xbb05091c),
        ],
        const [0, .2, .81, 1],
      );
    c.drawRect(const Rect.fromLTWH(0, 0, 960, 540), ink);
    const mint = Color(0xff9af5dc);
    label(
      c,
      'HYPERBLUR     /     MACOS',
      28,
      19,
      10,
      color: mint,
      tracking: 1.4,
    );
    label(c, titles[scene], 27, 33, 25);
    label(c, '${shapes.length} liquid particles', 932, 22, 16, right: true);
    label(c, labels[method.index], 28, 497, 14);
    label(
      c,
      purpose == 'play'
          ? '1 – 3   Scenes      /      Space   Filter'
          : '${env['HB_WIDTH']} px wide     /     σ 64 px     /     Live capture',
      932,
      497,
      13,
      right: true,
    );
  }

  @override
  bool shouldRepaint(_Glass oldDelegate) => true;
}
