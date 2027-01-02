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

const tau = 2 * math.pi;
const titles = ['Liquid orbit', 'Photon tide', 'Alpine drift'];
const counts = [17, 40, 64];

enum Method { balanced, fitted, shared, individual }

const labels = [
  'HyperBlur   /   Balanced',
  'HyperBlur   /   Spectral + fitted',
  'Flutter   /   One shared filter',
  'Flutter   /   Separate filters',
];
final env = Platform.environment;
final purpose = env['HB_ACTION'] ?? 'play';
final rootKey = GlobalKey();
final pictures = <ui.Image>[];
Directory? output;
int pending = 0;
final saved = <int>[];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await HyperBlurShaders.warmUp(strict: true);
  for (final name in ['tokyo_neon', 'alpine_golden']) {
    final data = await rootBundle.load('images/$name.jpg');
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    pictures.add((await codec.getNextFrame()).image);
    codec.dispose();
  }
  if (purpose == 'record')
    output = await Directory.systemTemp.createTemp('glass_motion_');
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
  late final double ratio;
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
          Method.values.byName(env['HB_METHOD'] ?? 'balanced'),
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
    final source = CustomPaint(
      painter: _Source(scene, time),
      size: Size.infinite,
    );
    final package = method == Method.balanced || method == Method.fitted;
    final overlay = ValueListenableBuilder<double>(
      valueListenable: time,
      builder: (_, t, child) {
        final shapes = orbs(scene, t, target);
        final regions = [
          for (final o in shapes)
            RRect.fromRectAndRadius(
              Rect.fromCircle(
                center: o.center * scale,
                radius: o.radius * scale,
              ),
              Radius.circular(o.radius * scale),
            ),
        ];
        final filter = ui.ImageFilter.blur(
          sigmaX: sigma,
          sigmaY: sigma,
          tileMode: TileMode.clamp,
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            if (package)
              HyperBlurPanelGroup(regions: regions)
            else if (method == Method.shared)
              ClipPath(
                clipper: _Union(regions),
                child: BackdropFilter(
                  filter: filter,
                  child: const SizedBox.expand(),
                ),
              )
            else
              for (final r in regions)
                Positioned.fromRect(
                  rect: r.outerRect,
                  child: ClipOval(
                    child: BackdropFilter(
                      filter: filter,
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
            IgnorePointer(
              child: CustomPaint(painter: _Glass(scene, t, shapes, method)),
            ),
          ],
        );
      },
    );
    final content = RepaintBoundary(
      key: rootKey,
      child: KeyedSubtree(
        key: ValueKey((index, scene, method)),
        child: package
            ? HyperBlurScope(
                background: source,
                overlay: overlay,
                updateEveryFrame: true,
                sigma: sigma,
                sampleFullImage: method == Method.fitted,
                sampling: HyperBlurSampling.spectral,
                reconstruction: method == Method.fitted
                    ? HyperBlurReconstruction.fitted
                    : HyperBlurReconstruction.cubic,
              )
            : Stack(fit: StackFit.expand, children: [source, overlay]),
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

class _Union extends CustomClipper<Path> {
  _Union(this.regions);
  final List<RRect> regions;
  @override
  Path getClip(Size size) {
    final p = Path();
    for (final r in regions) {
      p.addRRect(r);
    }
    return p;
  }

  @override
  bool shouldReclip(_Union oldClipper) => true;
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

class _Source extends CustomPainter {
  _Source(this.scene, this.time) : super(repaint: time);
  final int scene;
  final ValueNotifier<double> time;
  @override
  void paint(Canvas c, Size size) {
    c.scale(size.width / 960, size.height / 540);
    final t = time.value * tau / 8;
    const bounds = Rect.fromLTWH(0, 0, 960, 540);
    final ink = Paint();
    if (scene != 1) {
      final img = pictures[scene == 0 ? 0 : 1];
      final w = 1180 + 100 * math.cos(t);
      c.drawImageRect(
        img,
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        Rect.fromCenter(
          center: Offset(480 + 57 * math.sin(t), 270 + 28 * math.cos(t)),
          width: w,
          height: w * img.height / img.width,
        ),
        Paint()..filterQuality = FilterQuality.low,
      );
      c.drawColor(const Color(0x300b1530), BlendMode.srcOver);
    } else {
      c.drawColor(const Color(0xff0a0b25), BlendMode.src);
      for (int j = 0; j < 5; j++) {
        final center = Offset(
          480 + 360 * math.sin(t + j * 4),
          270 + 190 * math.cos(2 * t + j),
        );
        final color = [
          const Color(0xff2357f5),
          const Color(0xff01a3a3),
          const Color(0xff732dc1),
          const Color(0xffd83575),
          const Color(0xfff97f2b),
        ][j];
        ink.shader = ui.Gradient.radial(center, 380, [
          color,
          color.withAlpha(0),
        ]);
        c.drawRect(bounds, ink);
      }
      ink.shader = ui.Gradient.linear(
        Offset.zero,
        const Offset(920, 490),
        const [Color(0xaf9afff1), Color(0x2ee1cfff), Color(0xafffc9a2)],
      );
      ink.style = PaintingStyle.stroke;
      for (int k = 0; k < 52; k++) {
        final wave = Path();
        for (int j = 0; j <= 120; j++) {
          final x = j * 8.0;
          final y =
              268 +
              124 * math.cos(x * .008 + t + k * .035) +
              67 * math.sin(x * .015 - t * 2) +
              2 * (k - 26);
          if (j == 0) {
            wave.moveTo(x, y);
          } else {
            wave.lineTo(x, y);
          }
        }
        c.drawPath(wave, ink..strokeWidth = k % 6 == 0 ? 1.4 : .4);
      }
    }
    ink
      ..style = PaintingStyle.fill
      ..shader = null;
    for (int i = 0; i < 210; i++) {
      final f = hash(i + 2);
      final pt = Offset(
        (1020 * hash(i + 871) + t * 1020 / tau) % 1020 - 30,
        540 * hash(i + 250) + 28 * math.cos(t * 3 + i),
      );
      ink.color = Color.fromARGB((55 + 154 * f).round(), 255, 247, 212);
      c.drawCircle(pt, .35 + 1.65 * f * f, ink);
    }
  }

  @override
  bool shouldRepaint(_Source oldDelegate) => oldDelegate.scene != scene;
}

class _Glass extends CustomPainter {
  _Glass(this.scene, this.time, this.shapes, this.method);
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
    for (final o in shapes) {
      final p = o.center,
          r = o.radius,
          box = Rect.fromCircle(center: p, radius: r);
      ink
        ..style = PaintingStyle.fill
        ..shader = ui.Gradient.radial(
          p,
          r,
          const [
            Color(0x0089e7fa),
            Color(0x1542b8dd),
            Color(0x60010e36),
            Color(0x93bbeeff),
          ],
          const [0, .72, .93, 1],
        );
      c.drawCircle(p, r, ink);
      ink.shader = ui.Gradient.linear(
        box.topLeft,
        box.bottomRight,
        const [
          Color(0x9cffffff),
          Color(0x1cffffff),
          Color(0x00ffffff),
          Color(0x6b63c6fa),
        ],
        const [0, .28, .66, 1],
      );
      c.drawCircle(p, r, ink);
      ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..shader = ui.Gradient.linear(box.topLeft, box.bottomRight, const [
          Color(0xeeffffff),
          Color(0x44f7fcff),
          Color(0xc5d0faff),
        ]);
      c.drawCircle(p, r - .3, ink);
      ink
        ..strokeCap = StrokeCap.round
        ..strokeWidth = .043 * r
        ..shader = ui.Gradient.linear(box.topLeft, p, const [
          Color(0xffffffff),
          Color(0x00ffffff),
        ]);
      c.drawArc(
        box.deflate(.12 * r),
        3.64 + .16 * math.sin(time * 1.5 + p.dx * .02),
        .85,
        false,
        ink,
      );
      ink
        ..shader = null
        ..color = const Color(0xbbffffff)
        ..strokeWidth = .018 * r;
      c.drawArc(box.deflate(.065 * r), .64, .60, false, ink);
      ink
        ..style = PaintingStyle.fill
        ..color = const Color(0xaaffffff);
      c.drawCircle(p + Offset(-r * .51, -r * .59), r * .047, ink);
      for (int j = 0; j < (r > 55 ? 26 : 4); j++) {
        final a = tau * hash(j + 50) + time * math.pi / 4;
        final offset = Offset(
          math.cos(a) * r * .68 * hash(j),
          math.sin(a * 2) * r * .74 * hash(j + 12),
        );
        c.drawCircle(
          p + offset,
          r * .009 + .5 * hash(j),
          ink
            ..color = Color.fromARGB(
              (80 + 130 * hash(j + 9)).round(),
              215,
              246,
              255,
            ),
        );
      }
    }
    ink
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
    label(c, '${shapes.length} glass orbs', 932, 22, 16, right: true);
    label(c, labels[method.index], 28, 497, 14);
    label(
      c,
      purpose == 'play'
          ? '1 – 3   Scenes      /      Space   Filter'
          : '${size.width.round()} pt     /     σ 64 px     /     Live capture',
      932,
      497,
      13,
      right: true,
    );
  }

  @override
  bool shouldRepaint(_Glass oldDelegate) => true;
}
