part of 'main.dart';

// Sample a smooth union of deforming drops on a logical-space grid.
// Negative values are inside. The two roots on any edge share a vertex ID,
// so marching squares produces closed loops without per-bubble seams.
class Liquid {
  static const step = 3.0;
  static const pad = 150.0;
  static const nx = 421, ny = 281;
  static const gap = 19.0;
  final path = Path()..fillType = PathFillType.evenOdd;
  final influence = <Rect>[];
  final points = <Offset>[];
  final colors = <Color>[];
  final indices = <int>[];
  int loops = 0;

  Liquid(List<Orb> orbs, double time) {
    final f = Float32List(nx * ny)..fillRange(0, nx * ny, gap);
    final phase = time * tau / 8;
    for (int i = 0; i < orbs.length; i++) {
      final o = orbs[i];
      final r = o.radius;
      final theta = phase + i * 1.73;
      final stretch = 1 + .18 * math.sin(phase * 3 + i * 2.1);
      final co = math.cos(theta), si = math.sin(theta);
      final size = r * 1.34 + gap;
      influence.add(Rect.fromCircle(center: o.center, radius: size));
      final x0 = ((o.center.dx + pad - size) / step).floor().clamp(1, nx - 2);
      final x1 = ((o.center.dx + pad + size) / step).ceil().clamp(1, nx - 2);
      final y0 = ((o.center.dy + pad - size) / step).floor().clamp(1, ny - 2);
      final y1 = ((o.center.dy + pad + size) / step).ceil().clamp(1, ny - 2);
      for (int y = y0; y <= y1; y++) {
        final dy = y * step - pad - o.center.dy;
        for (int x = x0; x <= x1; x++) {
          final dx = x * step - pad - o.center.dx;
          final a = (dx * co + dy * si) / stretch;
          final b = (dy * co - dx * si) * stretch;
          final rr = a * a + b * b;
          final d =
              math.sqrt(rr) - r + .065 * a * (a * a - 3 * b * b) / (rr + 1);
          if (d >= gap) continue;
          final index = y * nx + x;
          final old = f[index];
          final u = math.max(0.0, gap - (old - d).abs());
          f[index] = math.min(old, d) - u * u / (4 * gap);
        }
      }
    }
    // Two IDs per vertex, one for its right edge and one for its lower edge.
    final next = <int, int>{};
    void line(int a, int b) {
      next[a] = b;
    }

    for (int y = 0; y < ny - 1; y++) {
      for (int x = 0; x < nx - 1; x++) {
        final k = y * nx + x;
        final code =
            (f[k] < 0 ? 1 : 0) |
            (f[k + 1] < 0 ? 2 : 0) |
            (f[k + nx + 1] < 0 ? 4 : 0) |
            (f[k + nx] < 0 ? 8 : 0);
        if (code == 0 || code == 15) continue;
        final top = 2 * k,
            right = top + 3,
            bottom = top + 2 * nx,
            left = top + 1;
        // Keep liquid to the right. Resolve diagonal saddles by the center.
        switch (code) {
          case 1:
            line(top, left);
          case 2:
            line(right, top);
          case 3:
            line(right, left);
          case 4:
            line(bottom, right);
          case 5:
            if (f[k] + f[k + 1] + f[k + nx] + f[k + nx + 1] < 0) {
              line(top, right);
              line(bottom, left);
            } else {
              line(top, left);
              line(bottom, right);
            }
          case 6:
            line(bottom, top);
          case 7:
            line(bottom, left);
          case 8:
            line(left, bottom);
          case 9:
            line(top, bottom);
          case 10:
            if (f[k] + f[k + 1] + f[k + nx] + f[k + nx + 1] < 0) {
              line(right, bottom);
              line(left, top);
            } else {
              line(right, top);
              line(left, bottom);
            }
          case 11:
            line(right, bottom);
          case 12:
            line(left, right);
          case 13:
            line(top, right);
          case 14:
            line(left, top);
        }
      }
    }
    while (next.isNotEmpty) {
      final first = next.keys.first;
      final ring = <Offset>[];
      int edge = first;
      do {
        final i = edge >> 1;
        final stride = edge.isEven ? 1 : nx;
        final t = f[i] / (f[i] - f[i + stride]);
        ring.add(
          Offset(
            (i % nx + (edge.isEven ? t : 0)) * step - pad,
            (i ~/ nx + (edge.isOdd ? t : 0)) * step - pad,
          ),
        );
        edge = next.remove(edge)!;
      } while (edge != first);
      if (ring.length >= 5) addRing(ring);
    }
  }

  void addRing(List<Offset> ring) {
    loops++;
    final n = ring.length;
    final start = points.length;
    final mid = (ring.last + ring.first) * .5;
    path.moveTo(mid.dx, mid.dy);
    for (int i = 0; i < n; i++) {
      final p = ring[i], q = ring[(i + 1) % n];
      final end = (p + q) * .5;
      path.quadraticBezierTo(p.dx, p.dy, end.dx, end.dy);
      final tangent = ring[(i + 2) % n] - ring[(i + n - 1) % n];
      final inward =
          Offset(-tangent.dy, tangent.dx) / math.max(.001, tangent.distance);
      final dot = (inward.dx * .61 + inward.dy * .792).clamp(-1.0, 1.0);
      final light = math.pow(dot.abs(), 6).toDouble();
      final hot = math.pow(math.max(dot, 0), 35).toDouble();
      // Four bands track the actual contour, including liquid necks.
      final width = math.min(8.0, n * .20);
      points.addAll([
        end,
        end + inward * .95,
        end + inward * width * .45,
        end + inward * width,
      ]);
      colors.addAll([
        Color.fromARGB((126 + 124 * light).round(), 191, 238, 255),
        Color.fromARGB((20 + 220 * light).round(), 240, 252, 255),
        Color.lerp(const Color(0x58011433), const Color(0xfaffffff), hot)!,
        const Color(0x0017546e),
      ]);
      for (int j = 0; j < 3; j++) {
        final a = start + 4 * i + j, b = start + 4 * ((i + 1) % n) + j;
        indices.addAll([a, b, a + 1, a + 1, b, b + 1]);
      }
    }
    path.close();
  }
}

class LiquidClip extends CustomClipper<Path> {
  LiquidClip(this.surface, this.scale);
  final Liquid surface;
  final double scale;
  @override
  Path getClip(Size size) => scale == 1
      ? surface.path
      : surface.path.transform(
          Matrix4.diagonal3Values(scale, scale, 1).storage,
        );
  @override
  bool shouldReclip(LiquidClip oldClipper) => true;
}
