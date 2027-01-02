part of 'main.dart';

// Fifty pairs of Cassini ovals. Each pair owns a disjoint 96 x 84
// design-space box. A shared curve controls the filter, tint and glints.
class Islands {
  final bool analytic;
  final bool package;
  final drops = <HyperBlurDrop>[];
  final poses =
      <({double x, double y, double co, double si, double a2, double b4})>[];
  final List<Path> groups;
  final Path outline = Path(), lights = Path();
  final dust = <Offset>[];
  int rings = 0;
  final variable = <({double sigma, Rect bounds})>[];
  final regions = <({int level, Rect bounds})>[];
  static final xs = List<double>.generate(
    25,
    (i) => .5 - .5 * math.cos(i * math.pi / 24),
  );
  Islands(
    int count,
    double seconds,
    Size size,
    Offset? touch, {
    bool probe = false,
    this.analytic = false,
    this.package = false,
  }) : groups = List.generate(count, (_) => Path()) {
    if (probe) {
      for (int k = 0; k < count; k++) {
        groups[k].addRect(
          Rect.fromLTRB(
            0,
            size.height * k / count,
            size.width,
            size.height * (k + 1) / count,
          ),
        );
      }
      for (int k = 0; k < count; k++) {
        regions.add((level: k, bounds: groups[k].getBounds()));
        if (continuous)
          variable.add((sigma: strengths[k], bounds: regions.last.bounds));
        outline.addPath(groups[k], Offset.zero);
      }
      return;
    }
    if (panel) {
      final width = size.width / count, height = size.height / 8;
      for (int i = 0; i < count; i++) {
        final rect = Rect.fromLTWH(
          width * i,
          size.height - height,
          width,
          height,
        ).deflate(height * .07);
        outline.addRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(height * .19)),
        );
        variable.add((
          sigma: 76 + 28 * math.sin(2.4 * i + seconds * 1.7),
          bounds: rect,
        ));
        rings++;
      }
      return;
    }
    final sx = size.width / 960, sy = size.height / 540;
    final t = seconds * math.pi / 4;
    for (int i = 0; i < 50; i++) {
      final col = i % 10, row = i ~/ 10;
      final center = Offset(48 + 96.0 * col, 100 + 84.0 * row);
      final phase = 2.4 * i + t + row * .31;
      final x0 = center.dx + 3 * math.cos(phase * 2);
      final y0 = center.dy + 5 * math.sin(2 * t + col + row);
      double distance = 18 + 9.5 * math.sin(2 * t + 2.4 * i);
      if (touch != null) {
        final delta = touch - Offset(x0, y0);
        distance *= 1 - .76 * math.exp(-delta.distanceSquared / 8000);
      }
      final angle = .54 * math.sin(t * 2 + row * 1.7 + col * .6);
      final r = 11.6 + 1.2 * math.cos(i * 1.52 + 3 * t);
      final a2 = distance * distance;
      final b2 = r * math.sqrt(4 * a2 + r * r);
      final minX = math.sqrt(math.max(0.0, a2 - b2)), maxX = math.sqrt(a2 + b2);
      final split = a2 > b2;
      final co = math.cos(angle), si = math.sin(angle);
      final level = (i * 3 + row * 2) % count;
      final path = groups[level];
      regions.add((
        level: level,
        bounds: Rect.fromCenter(
          center: Offset(center.dx * sx, center.dy * sy),
          width: 96 * sx,
          height: 84 * sy,
        ),
      ));
      if (continuous)
        variable.add((
          sigma: 76 + 28 * math.sin(t * 1.7 + i * 2.4),
          bounds: regions.last.bounds,
        ));
      Offset point(double x, double y) =>
          Offset((x0 + co * x - si * y) * sx, (y0 + si * x + co * y) * sy);
      if (analytic) {
        if (package) {
          drops.add(
            HyperBlurDrop(
              center: Offset(x0, y0),
              radius: r,
              halfSeparation: distance,
              angle: angle,
              sigma: variable.last.sigma,
              clip: Rect.fromCenter(center: center, width: 96, height: 84),
            ),
          );
        } else {
          poses.add((x: x0, y: y0, co: co, si: si, a2: a2, b4: b2 * b2));
        }
        rings += split ? 2 : 1;
      }
      for (int side = 0; !analytic && side < (split ? 2 : 1); side++) {
        rings++;
        final lo = split ? minX : -maxX;
        final values = <Offset>[];
        for (int j = 0; j < 48; j++) {
          final x =
              (lo + (maxX - lo) * xs[j <= 24 ? j : 48 - j]) *
              (side == 0 ? 1 : -1);
          final y = math.sqrt(
            math.max(0.0, math.sqrt(4 * x * x * a2 + b2 * b2) - a2 - x * x),
          );
          values.add(point(x, j <= 24 ? -y : y));
        }
        var start = (values.last + values.first) * .5;
        path.moveTo(start.dx, start.dy);
        for (int j = 0; j < 48; j++) {
          final p = values[j], q = values[(j + 1) % 48];
          final end = (p + q) * .5;
          path.quadraticBezierTo(p.dx, p.dy, end.dx, end.dy);
          // Highlight the upper left and the opposing internal reflection.
          final slope = (q.dx - p.dx) * .76 - (q.dy - p.dy) * .65;
          if (slope.abs() > .91 * (q - p).distance &&
              (p.dy < y0 * sy || j % 4 != 0)) {
            lights.moveTo(start.dx, start.dy);
            lights.quadraticBezierTo(p.dx, p.dy, end.dx, end.dy);
          }
          start = end;
        }
        path.close();
      }
      for (final s in [-1, 1]) {
        final x = distance * s;
        dust.add(point(x - 4, r * .39 * math.sin(phase * 2)));
        dust.add(point(x + 4 * math.sin(phase), r * .47 * math.cos(phase)));
      }
    }
    for (final p in groups) {
      outline.addPath(p, Offset.zero);
    }
  }
}

class ShapeClip extends CustomClipper<Path> {
  final Path path;
  ShapeClip(this.path);
  @override
  Path getClip(Size size) => path;
  @override
  bool shouldReclip(ShapeClip oldClipper) => true;
}

class FocusPaint extends CustomPainter {
  final Islands shapes;
  final Frame source;
  final String method;
  final List<double> radii;
  final bool probe, blurOn;
  final List<ui.FragmentShader> shaders;
  final double dpr;
  FocusPaint(
    this.shapes,
    this.source,
    this.method,
    this.radii,
    this.dpr,
    this.probe,
    this.blurOn,
    this.shaders,
  );
  void paintImplicit(Canvas canvas, Size size) {
    final atlas = source.atlas;
    if (shapes.package && !probe) {
      liveGlass.draw(
        canvas,
        atlas!,
        Offset.zero & size,
        shapes.drops,
        designSize: const Size(960, 540),
        bounded: method != 'gpuOpen5',
      );
      return;
    }
    final texture = atlas?.image ?? source.full;
    final widths = atlas?.sigmas ?? const [48.0, 104.0];
    final h = texture.height / widths.length;
    final ink = Paint();
    for (int i = 0; i < shapes.variable.length; i++) {
      final item = shapes.variable[i];
      int lo = 0;
      while (lo + 2 < widths.length && widths[lo + 1] < item.sigma) {
        lo++;
      }
      final a = widths[lo] * widths[lo], b = widths[lo + 1] * widths[lo + 1];
      final t = ((item.sigma * item.sigma - a) / (b - a) * 255).round() / 255;
      final pose = probe ? null : shapes.poses[i];
      final shader = shaders[i]
        ..setFloat(0, 960 / size.width)
        ..setFloat(1, 540 / size.height)
        ..setFloat(2, (source.full.width - source.extra) / 960 / 32)
        ..setFloat(3, source.height / 540 / 32)
        ..setFloat(4, pose?.x ?? 0)
        ..setFloat(5, pose?.y ?? 0)
        ..setFloat(6, pose?.co ?? 1)
        ..setFloat(7, pose?.si ?? 0)
        ..setFloat(8, pose?.a2 ?? 1)
        ..setFloat(9, pose?.b4 ?? 1)
        ..setFloat(10, 960 / (source.full.width - source.extra))
        ..setFloat(11, atlas == null ? 0 : 1)
        ..setFloat(12, texture.width.toDouble())
        ..setFloat(13, texture.height.toDouble())
        ..setFloat(14, lo * h)
        ..setFloat(15, h)
        ..setFloat(16, t)
        ..setFloat(17, probe ? 1 : 0)
        ..setFloat(18, source.offset / 32)
        ..setImageSampler(0, texture, filterQuality: ui.FilterQuality.low);
      canvas.drawRect(item.bounds, ink..shader = shader);
    }
  }

  @override
  void paint(Canvas c, Size size) {
    final rect = Offset.zero & size;
    final world = Rect.fromLTWH(
      -source.offset / dpr,
      0,
      source.full.width / dpr,
      size.height,
    );
    final ink = Paint()..filterQuality = FilterQuality.none;
    void draw(ui.Image img) {
      c.drawImageRect(
        img,
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        source.extra == 0 ? rect : world,
        ink,
      );
    }

    if (source.background != null) {
      c.save();
      c.scale(1 / dpr);
      source.background!(c);
      c.restore();
    } else if (method != 'backdrop') {
      draw(source.full);
    }
    if (method != 'backdrop' && blurOn) {
      if (shapes.analytic) {
        paintImplicit(c, size);
      } else if (continuous) {
        if (method != 'clear') {
          c.save();
          c.clipPath(shapes.outline);
          source.atlas!.drawOpaqueRegions(
            c,
            source.extra == 0 ? rect : world,
            shapes.variable,
          );
          c.restore();
        }
      } else if (method == 'grid') {
        final sheet = source.small!;
        final dx = 32 * size.width / source.full.width,
            dy = 32 * size.height / source.height;
        final h = sheet.height ~/ radii.length;
        final transforms = <ui.RSTransform>[];
        final sources = <Rect>[];
        for (final region in shapes.regions) {
          final b = region.bounds.intersect(rect);
          final x = b.left / dx, y = b.top / dy;
          transforms.add(ui.RSTransform(1, 0, x, y));
          sources.add(
            Rect.fromLTWH(
              2 + x,
              2 + y + h * region.level,
              b.width / dx,
              b.height / dy,
            ),
          );
        }
        c.save();
        c.clipPath(shapes.outline);
        c.scale(dx, dy);
        c.drawAtlas(
          sheet,
          transforms,
          sources,
          null,
          null,
          null,
          Paint()..filterQuality = FilterQuality.low,
        );
        c.restore();
      } else if (source.atlas != null && method != 'strips') {
        c.save();
        c.clipPath(shapes.outline);
        source.atlas!.drawRegions(c, rect, shapes.regions);
        c.restore();
      } else {
        for (int i = 0; i < shapes.groups.length; i++) {
          c.save();
          c.clipPath(shapes.groups[i]);
          if (source.atlas != null) {
            source.atlas!.drawLevel(c, i, rect);
          } else if (source.small != null) {
            final sheet = source.small!;
            final h = sheet.height / radii.length;
            c.drawImageRect(
              sheet,
              Rect.fromLTWH(0, i * h, sheet.width.toDouble(), h),
              rect,
              ink..filterQuality = FilterQuality.low,
            );
          } else {
            final r = radii[i] / dpr;
            ink.imageFilter = ui.ImageFilter.blur(
              sigmaX: r,
              sigmaY: r,
              tileMode: TileMode.clamp,
            );
            draw(source.full);
          }
          c.restore();
        }
      }
    }
    if (probe) return;
    final unit = size.width / 960;
    final p = Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        size.bottomRight(Offset.zero),
        const [Color(0x327bdfff), Color(0x18fff2fa), Color(0x459aabff)],
        const [0, .5, 1],
      );
    c.drawPath(shapes.outline, p);
    p
      ..style = PaintingStyle.stroke
      ..shader = null
      ..color = const Color(0x57041741)
      ..strokeWidth = 3.6 * unit;
    c.drawPath(shapes.outline, p);
    p
      ..strokeWidth = 1.3 * unit
      ..color = const Color(0x9fcefbff);
    c.drawPath(shapes.outline, p);
    p
      ..strokeWidth = 1.1 * unit
      ..color = Colors.white
      ..strokeCap = StrokeCap.round;
    c.drawPath(shapes.lights, p);
    p.strokeWidth = 1.9 * unit;
    if (!panel) c.drawPoints(ui.PointMode.points, shapes.dust, p);
    c.scale(unit, size.height / 540);
    p
      ..style = PaintingStyle.fill
      ..color = Colors.white
      ..shader = ui.Gradient.linear(
        Offset.zero,
        const Offset(0, 540),
        const [
          Color(0xc4020a27),
          Color(0x00020a27),
          Color(0x00020a27),
          Color(0xb3020a27),
        ],
        const [0, .19, .82, 1],
      );
    c.drawRect(const Rect.fromLTWH(0, 0, 960, 540), p);
    void label(
      String text,
      double x,
      double y,
      double font, {
      bool right = false,
    }) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: font,
            fontWeight: FontWeight.w600,
            color: Colors.white,
            letterSpacing: font > 16 ? -.4 : .8,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(c, Offset(x - (right ? painter.width : 0), y));
      painter.dispose();
    }

    if (panel) {
      label('Depth controls', 24, 17, 23);
      for (int i = 0; i < 8; i++) {
        label('0${i + 1}', 48 + 120.0 * i, 494, 15);
      }
      return;
    }
    label('Depth in motion', 24, 17, 23);
    label(
      continuous
          ? '100 DROPS    /    CONTINUOUS DEPTH'
          : '100 DROPS    /    ${shapes.groups.length} BLUR LEVELS',
      936,
      24,
      12,
      right: true,
    );
    label(live ? "Live glass" : names[method]!, 24, 501, 15);
    label(
      '${source.full.width} × ${source.height}   •   LIVE',
      936,
      503,
      12,
      right: true,
    );
  }

  @override
  bool shouldRepaint(FocusPaint old) => true;
}

class Lights extends CustomPainter {
  final List<ui.FragmentShader> shaders;
  final int count;
  final double t;
  Lights(this.shaders, this.count, this.t);
  @override
  void paint(Canvas canvas, Size size) {
    for (int k = 0; k < count; k++) {
      final s = shaders[k]
        ..setFloat(0, size.width)
        ..setFloat(1, size.height)
        ..setFloat(2, t)
        ..setFloat(3, k.toDouble());
      canvas.drawRect(Offset.zero & size, Paint()..shader = s);
    }
  }

  @override
  bool shouldRepaint(Lights old) => true;
}
