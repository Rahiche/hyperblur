import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

void main() => runApp(
  MaterialApp(
    theme: ThemeData.dark(useMaterial3: true).copyWith(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff82eed8),
        brightness: Brightness.dark,
      ),
    ),
    debugShowCheckedModeBanner: false,
    home: const Studio(),
  ),
);

class Studio extends StatefulWidget {
  const Studio({super.key});
  @override
  State<Studio> createState() => _StudioState();
}

class _StudioState extends State<Studio> {
  final Future<WideImageBlur> ready = WideImageBlur.load();
  late final ui.Image source = makeArt();
  int view = 0;
  double split = 0.33;

  @override
  void dispose() {
    ready.then<void>((blur) => blur.dispose(), onError: (Object _) {});
    source.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xff0c1119),
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, box) {
          void seek(Offset point) =>
              setState(() => split = (point.dx / box.maxWidth).clamp(0, 1));
          return FutureBuilder<WideImageBlur>(
            future: ready,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(child: Text(snapshot.error.toString()));
              }
              final blur = snapshot.data;
              if (blur == null) {
                return const Center(child: CircularProgressIndicator());
              }
              return Stack(
                fit: StackFit.expand,
                children: [
                  Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (e) => seek(e.localPosition),
                    onPointerMove: (e) => seek(e.localPosition),
                    onPointerUp: (e) => seek(e.localPosition),
                    child: CustomPaint(
                      painter: StudyPainter(source, blur, view, split),
                    ),
                  ),
                  Positioned(
                    top: 18,
                    left: 18,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xe0111520),
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Wide blur',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              'Drag the divider to reveal detail',
                              style: TextStyle(
                                color: Color(0xffbbcfdb),
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Align(
                    alignment: const Alignment(0, .86),
                    child: Material(
                      color: const Color(0xf8111520),
                      borderRadius: BorderRadius.circular(32),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: SegmentedButton<int>(
                          segments: const [
                            ButtonSegment(value: 0, label: Text('HyperBlur')),
                            ButtonSegment(value: 1, label: Text('Flutter')),
                          ],
                          selected: {view},
                          onSelectionChanged: (choice) =>
                              setState(() => view = choice.single),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    ),
  );
}

// Original geometric still. No assets or plugins are required.
ui.Image makeArt() {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  const rect = Rect.fromLTWH(0, 0, 1920, 1080);
  c.drawRect(
    rect,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xff091734),
          Color(0xff2856b3),
          Color(0xff0cc9ae),
          Color(0xffffcf76),
        ],
      ).createShader(rect),
  );
  const palette = [
    0xfffdf1c9,
    0xfffe924d,
    0xfff44167,
    0xffc82977,
    0xff6d3df0,
    0xff26244a,
    0xff0b153c,
  ];
  for (int i = 0; i < palette.length; i++) {
    final d = i * 90.0;
    final p = Path()
      ..moveTo(-20, 500 + d)
      ..cubicTo(440, 720 + d, 780, 60 + d, 1230, 330 + d)
      ..cubicTo(1670, 610 + d, 1730, 160 + d, 2000, 210 + d)
      ..lineTo(2000, 1200)
      ..lineTo(-20, 1200)
      ..close();
    c.drawPath(p, Paint()..color = Color(palette[i]));
  }
  c.drawCircle(
    const Offset(815, 218),
    99,
    Paint()..color = const Color(0xfffff8cb),
  );
  final random = math.Random(56);
  for (int i = 0; i < 280; i++) {
    c.drawCircle(
      Offset(random.nextDouble() * 1920, random.nextDouble() * 1080),
      random.nextDouble() * 5,
      Paint()..color = const Color(0x99ffffff),
    );
  }
  final pic = rec.endRecording();
  final img = pic.toImageSync(1920, 1080);
  pic.dispose();
  return img;
}

class StudyPainter extends CustomPainter {
  const StudyPainter(this.source, this.blur, this.mode, this.split);
  final ui.Image source;
  final WideImageBlur blur;
  final int mode;
  final double split;
  @override
  void paint(Canvas canvas, Size size) {
    final k = math.max(size.width / source.width, size.height / source.height);
    final x = split * size.width;
    final w = source.width.toDouble(), h = source.height.toDouble();
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate((size.width - k * w) / 2, (size.height - k * h) / 2);
    canvas.scale(k);
    canvas.drawImage(
      source,
      Offset.zero,
      Paint()..filterQuality = FilterQuality.low,
    );
    canvas.clipRect(Rect.fromLTRB(w / 2 + (x - size.width / 2) / k, 0, w, h));
    if (mode == 0) {
      blur.draw(canvas, source);
    } else {
      // Measured 10–90% edge calibration for this SDK on Impeller Metal.
      final sigma = ui.ImageFilter.isShaderFilterSupported ? 110.855253 : 64.0;
      canvas.drawImage(
        source,
        Offset.zero,
        Paint()
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: sigma,
            sigmaY: sigma,
            tileMode: TileMode.clamp,
          ),
      );
    }
    canvas.restore();
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 1.5,
    );
    canvas.drawCircle(
      Offset(x, size.height * .5),
      18,
      Paint()..color = Colors.white,
    );
    for (final d in [-1, 1]) {
      final y = size.height * .5;
      canvas.drawPath(
        Path()
          ..moveTo(x + d * 4, y - 4)
          ..lineTo(x + d * 8, y)
          ..lineTo(x + d * 4, y + 4),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = const Color(0xff161f28),
      );
    }
  }

  @override
  bool shouldRepaint(StudyPainter old) =>
      old.mode != mode ||
      old.split != split ||
      old.source != source ||
      old.blur != blur;
}
