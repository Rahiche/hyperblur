// Offline captures of package widgets. Run via record_flutter.py on macOS.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:hyperblur/hyperblur.dart';

final _frames = int.parse(Platform.environment['HB_FRAMES'] ?? '240');
final _width = int.parse(Platform.environment['HB_WIDTH'] ?? '1920');
final _case = int.parse(Platform.environment['HB_CASE'] ?? '0');
const _titles = [
  'Drifting card',
  'Shared capture',
  'Fine details',
  '32 glass panels',
  'Scroll history',
  'Layered panels',
  'Moving lines · Original',
  'Moving lines · Spectral',
  'Moving lines · Cached',
  'Panel grid · Cached',
  'Moving lines · Fitted',
  'Panel grid · Fitted',
];
const _details = [
  'Full capture   /   Complementary 16',
  'Balanced   /   Reduced capture',
  'Dense   /   Full coverage',
  'Full capture   /   One union clip',
  'Temporal   /   Fractional shift',
  'Overlapping regions   /   One union clip',
  'Full capture   /   Complementary 16   /   Cubic',
  'Full capture   /   Spectral 16   /   Cubic',
  'Full capture   /   Spectral 16   /   Cached cubic',
  '32 panels   /   Spectral 16   /   Cached cubic',
  'Full capture   /   Spectral 16   /   Fitted knots',
  '32 panels   /   Spectral 16   /   Fitted knots',
];

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  await HyperBlurShaders.warmUp(strict: true);
  final key = GlobalKey();
  final time = ValueNotifier(0.0);
  final controller = HyperBlurScopeController();
  final background = CustomPaint(painter: _Scene(time), size: Size.infinite);
  final tier = switch (_case) {
    2 => HyperBlurTier.exact,
    4 => HyperBlurTier.temporal,
    _ => HyperBlurTier.balanced,
  };
  final ratio = _width / 960;
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: FittedBox(
        child: SizedBox(
          width: 960,
          height: 540,
          child: MediaQuery(
            data: MediaQueryData(
              size: const Size(960, 540),
              devicePixelRatio: ratio,
            ),
            child: DefaultTextStyle(
              style: const TextStyle(
                fontFamily: 'Arial',
                fontWeight: FontWeight.bold,
                color: Colors.white,
                fontSize: 16,
              ),
              child: RepaintBoundary(
                key: key,
                child: HyperBlurScope(
                  controller: controller,
                  sigma: 64 / ratio,
                  tier: tier,
                  sampleFullImage: _case != 1,
                  sampling: _case >= 7
                      ? HyperBlurSampling.spectral
                      : HyperBlurSampling.complementary,
                  reconstruction: _case >= 10
                      ? HyperBlurReconstruction.fitted
                      : _case >= 8
                      ? HyperBlurReconstruction.cached
                      : HyperBlurReconstruction.cubic,
                  background: background,
                  overlay: ValueListenableBuilder<double>(
                    valueListenable: time,
                    builder: (_, t, child) => _surfaces(t),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await binding.endOfFrame;
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  // One outgoing frame stream with no inbound commands or user data.
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  debugPrintSynchronously('HB_STREAM ${server.port}');
  final stream = await server.first;
  await server.close();
  try {
    for (int i = 0; i < _frames; i++) {
      time.value = i / _frames;
      final shift = _case == 4 && i > 0 ? const Offset(0, 2.5) : Offset.zero;
      controller.markNeedsCapture(shift);
      await binding.endOfFrame;
      // Flush the post-paint handoff before recording the settled frame.
      await binding.endOfFrame;
      final image = await boundary.toImage(pixelRatio: ratio);
      try {
        final raw = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        stream.add(
          raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
        );
        await stream.flush();
      } finally {
        image.dispose();
      }
    }
  } finally {
    await stream.close();
  }
  debugPrintSynchronously('HB_COMPLETE');
}

Widget _label(
  String text,
  double size, {
  Color color = Colors.white,
  double tracking = 0,
}) => Text(
  text,
  style: TextStyle(
    fontSize: size,
    color: color,
    letterSpacing: tracking,
    height: 1.1,
  ),
);

Widget _surfaces(double t) {
  const mint = Color(0xff83eada);
  final a = t * 2 * math.pi;
  final center = Offset(480 + 150 * math.sin(a), 276 + 38 * math.cos(a));
  const radius = Radius.circular(14);
  final panels = <RRect>[];
  if (_case == 3 || _case == 9 || _case == 11) {
    for (int n = 0; n < 32; n++) {
      final left = 35 + (n % 8) * 112 + 10 * math.sin(a);
      final top = 90 + (n ~/ 8) * 96 + 12 * math.sin(a + (n % 8) * .7);
      panels.add(
        RRect.fromRectAndRadius(Rect.fromLTWH(left, top, 102, 83), radius),
      );
    }
  }
  if (_case == 5) {
    for (int n = 0; n < 6; n++) {
      panels.add(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(
              480 + 275 * math.sin(a + n * 1.047),
              276 + 103 * math.cos(2 * a + n * 1.047),
            ),
            width: 230,
            height: 153,
          ),
          const Radius.circular(32),
        ),
      );
    }
  }
  return Stack(
    fit: StackFit.expand,
    children: [
      if (panels.isNotEmpty) ...[
        HyperBlurPanelGroup(
          regions: panels,
          tintColor: Colors.white,
          tintStrength: .06,
        ),
        CustomPaint(painter: _Outline(panels)),
      ] else if (_case == 0 || _case == 4)
        Positioned(
          left: center.dx - 190,
          top: center.dy - 102,
          width: 380,
          height: 204,
          child: HyperBlurCard(
            tintStrength: .11,
            padding: const EdgeInsets.all(25),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _label(
                  _case == 0
                      ? 'COLOR STUDY     /     01'
                      : 'MOTION STUDY     /     05',
                  12,
                  tracking: 1.7,
                ),
                const Spacer(),
                _label(
                  _case == 0 ? 'Afterglow' : 'Slow scroll',
                  42,
                  tracking: -1.2,
                ),
                const SizedBox(height: 6),
                _label(
                  _case == 0
                      ? 'A single frosted surface'
                      : 'Reprojected background',
                  16,
                  color: const Color(0xeaffffff),
                ),
              ],
            ),
          ),
        )
      else
        for (int i = 0; i < 4; i++)
          Positioned(
            left: 66 + i * 211,
            top: 138 + 30 * math.sin(a + i * 1.6),
            width: 194,
            height: 266,
            child: HyperBlurCard(
              tintStrength: .1,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _label('0${i + 1}', 28),
                  const Spacer(),
                  _label(['Clay', 'Indigo', 'Coral', 'Iris'][i], 26),
                  const SizedBox(height: 7),
                  _label('Glass surface', 13, color: const Color(0xeaffffff)),
                ],
              ),
            ),
          ),
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: 59,
        child: ColoredBox(
          color: const Color(0xff070d18),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 27),
            child: Row(
              children: [
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _label('${21 + _case}   /   ${_titles[_case]}', 21),
                    const SizedBox(height: 4),
                    _label(
                      'HYPERBLUR      /      σ 64 PX      /      WIDGET CAPTURE',
                      11,
                      color: const Color(0xff9aaec5),
                    ),
                  ],
                ),
                const Spacer(),
                _label(
                  'FLUTTER     /     $_width × ${_width * 9 ~/ 16}     /     30 FPS',
                  13,
                  color: mint,
                ),
              ],
            ),
          ),
        ),
      ),
      Positioned(
        bottom: 0,
        left: 0,
        right: 0,
        height: 39,
        child: ColoredBox(
          color: const Color(0xff070d18),
          child: Center(child: _label(_details[_case], 17)),
        ),
      ),
      Positioned(
        bottom: 0,
        left: 0,
        height: 2,
        width: t * 960,
        child: const ColoredBox(color: mint),
      ),
    ],
  );
}

class _Outline extends CustomPainter {
  _Outline(this.shapes);
  final List<RRect> shapes;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..color = const Color(0x9bffffff)
      ..strokeWidth = 1;
    for (final shape in shapes) {
      canvas.drawRRect(shape, paint);
    }
  }

  @override
  bool shouldRepaint(_Outline oldDelegate) => true;
}

class _Scene extends CustomPainter {
  _Scene(this.time) : super(repaint: time);
  final ValueNotifier<double> time;
  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value * 2 * math.pi;
    const colors = [
      Color(0xff180f47),
      Color(0xff4e49f7),
      Color(0xfffa7352),
      Color(0xffffb872),
      Color(0xffe53d69),
      Color(0xff701cd3),
      Color(0xff1a288e),
      Color(0xff0f1540),
    ];
    canvas.drawColor(colors.first, BlendMode.src);
    final ink = Paint();
    if (_case == 4) {
      for (int i = 0; i < 18; i++) {
        final y = i * 100 - time.value * 600;
        for (int j = 0; j < 10; j++) {
          final rect = Rect.fromLTWH(j * 100 - 20, y + 2, 96, 96);
          ink.color = colors[1 + (i * 3 + j * 5) % 6];
          canvas.drawRRect(
            RRect.fromRectAndRadius(rect, const Radius.circular(16)),
            ink,
          );
          ink.color = const Color(0x70ffffff);
          canvas.drawCircle(rect.center, 10.0 + (j * 7 + i * 3) % 29, ink);
        }
      }
      return;
    }
    for (int i = 0; i < 7; i++) {
      final path = Path()..moveTo(0, size.height);
      for (int x = 0; x <= 960; x += 4) {
        final y =
            52 +
            i * 71 +
            76 * math.sin(x * .009 + i * .57 + t) +
            42 * math.cos(x * .004 - i * .34 - t) +
            .08 * (x - 480);
        path.lineTo(x.toDouble(), y);
      }
      path.lineTo(size.width, size.height);
      path.close();
      ink.shader = ui.Gradient.linear(
        Offset(0, 60.0 * i),
        Offset(960, 70.0 * i + 80),
        [colors[i + 1], colors[(i + 4) % 8], colors[(i + 2) % 8]],
        const [0, .5, 1],
      );
      canvas.drawPath(path, ink);
      ink.shader = null;
      ink
        ..color = const Color(0x66ffffff)
        ..strokeWidth = 1
        ..style = PaintingStyle.stroke;
      canvas.drawPath(path, ink);
      ink.style = PaintingStyle.fill;
    }
    ink.color = const Color(0xbafff8d8);
    canvas.drawCircle(
      Offset(320 + 184 * math.cos(t), 210 + 54 * math.sin(t)),
      63,
      ink,
    );
    if (_case == 1 || _case == 2 || (_case >= 6 && _case <= 8) || _case == 10) {
      ink.color = const Color(0xbfffffff);
      for (int y = 0; y < 560; y += 8) {
        final pos = y - 8.0 * (time.value * 10 % 1);
        canvas.drawLine(
          Offset(0, pos),
          Offset(960, pos),
          ink..strokeWidth = .5,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Scene oldDelegate) => oldDelegate.time != time;
}
