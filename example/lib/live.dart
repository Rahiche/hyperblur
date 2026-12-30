// Run with: ./example/run_live.sh
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:hyperblur/hyperblur.dart';

void main() {
  runApp(
    const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(backgroundColor: Color(0xff0b1120), body: LiveScene()),
    ),
  );
}

class LiveScene extends StatefulWidget {
  const LiveScene({super.key});
  @override
  State<LiveScene> createState() => _LiveSceneState();
}

class _LiveSceneState extends State<LiveScene>
    with SingleTickerProviderStateMixin {
  late final clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 12),
  )..repeat();
  HyperBlurDropPainter? glass;

  @override
  void initState() {
    super.initState();
    HyperBlurDropPainter.create().then((value) {
      if (!mounted) {
        value?.dispose();
        return;
      }
      setState(() {
        glass = value;
      });
    });
  }

  @override
  void dispose() {
    glass?.dispose();
    clock.dispose();
    super.dispose();
  }

  void paintScene(Canvas c, Size size) {
    final t = 2 * math.pi * clock.value;
    final ink = Paint()
      ..shader = LinearGradient(
        begin: Alignment(-1, math.sin(t)),
        end: Alignment(1, math.cos(t)),
        colors: const [Color(0xff141137), Color(0xff00668c), Color(0xff114031)],
      ).createShader(Offset.zero & size);
    c.drawRect(Offset.zero & size, ink);
    c.save();
    c.translate(size.width / 2, size.height / 2);
    c.rotate(.4 * math.sin(t));
    final extent = size.longestSide;
    for (int i = -10; i < 11; i++) {
      final y = extent * (i * .075 + .06 * math.sin(t * 2 + i * .7));
      final r = Rect.fromCenter(
        center: Offset(0, y),
        width: extent * 2,
        height: extent * .043,
      );
      ink.shader = LinearGradient(
        colors: const [
          Color(0x0029f5de),
          Color(0xff61f4e0),
          Color(0xfffe795b),
          Color(0x00073167),
        ],
        stops: [0, .4 + .18 * math.sin(t + i), .74 + .12 * math.cos(t - i), 1],
      ).createShader(r);
      c.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(12)), ink);
    }
    c.restore();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        if (clock.isAnimating) {
          clock.stop();
        } else {
          clock.repeat();
        }
      },
      child: HyperBlurLive(
        repaint: clock,
        paintBackground: paintScene,
        paintGlass: (canvas, size, atlas) {
          final painter = glass;
          if (painter == null) {
            canvas.save();
            canvas.clipRRect(
              RRect.fromRectAndRadius(
                (Offset.zero & size).deflate(size.shortestSide * .12),
                const Radius.circular(40),
              ),
            );
            atlas.drawLevel(canvas, 2, Offset.zero & size);
            canvas.restore();
            return;
          }
          final t = clock.value * 2 * math.pi;
          final columns = math.max(2, (size.width / 110).round());
          final rows = math.max(2, (size.height / 100).round());
          final w = size.width / columns, h = size.height / rows;
          final unit = math.min(w, h);
          painter.draw(canvas, atlas, Offset.zero & size, [
            for (int i = 0; i < columns * rows; i++)
              HyperBlurDrop(
                center: Offset(
                  w * (i % columns + .5 + .04 * math.cos(t + i)),
                  h * (i ~/ columns + .5 + .07 * math.sin(2 * t + i)),
                ),
                radius: unit * .135,
                halfSeparation: unit * (.19 + .08 * math.sin(t * 3 + i * 2.4)),
                angle: .67 * math.cos(t + i * .71),
                sigma: 76 + 28 * math.sin(t * 2 + i * 1.3),
              ),
          ]);
        },
      ),
    );
  }
}
