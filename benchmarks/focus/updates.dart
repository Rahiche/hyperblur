part of 'main.dart';

// The source renderer knows which pixels changed. No difference image,
// readback or motion estimation is performed during frame timing.
class Edits {
  final cache = HyperBlurAtlasCache(tolerance: 2, incremental: true);
  final patch = HyperBlurAtlasCache(incremental: true);
  final gate = HyperBlurAtlasCache(incremental: false, tolerance: 2);
  final actions = <int, String>{};
  int step = 0, reused = 0;
  double worst = 0;
  ui.Image? prior;
  Rect region(Size size, int scene, int i) {
    if (scene == 3) return Offset.zero & size;
    final x = (size.width * .45).floorToDouble(),
        y = (size.height * .45).floorToDouble();
    return scene == 2 && i % 4 == 0
        ? Rect.fromLTWH(x, y, 288, 160)
        : Rect.fromLTWH(x, y, 10, 10);
  }

  final layouts = <int, List<Rect>>{};
  List<Rect> dots(Size size, int scene) => layouts.putIfAbsent(
    scene,
    () => [
      for (int y = 40; y + 16 < size.height; y += 128)
        for (int x = 44; x + 8 < size.width; x += 128)
          Rect.fromLTWH(
            x.toDouble() - (scene == 5 && (x ~/ 128).isOdd ? 96 : 0),
            y.toDouble(),
            8,
            16,
          ),
    ],
  );

  void paint(Canvas c, Size size, int scene, int i) {
    if (scene == 3) return;
    if (scene >= 4) {
      final ink = Paint()..isAntiAlias = false;
      int k = 0;
      for (final r in dots(size, scene)) {
        ink.color = mode == 'bench'
            ? (i.isOdd ? const Color(0xffffffff) : const Color(0xff000000))
            : Color.lerp(
                const Color(0xff0a1f38),
                const Color(0xfffedd8f),
                math
                    .pow(
                      .5 +
                          .5 *
                              math.sin(
                                i * math.pi / 60 + k++ * 2.41 + r.left * .006,
                              ),
                      3,
                    )
                    .toDouble(),
              )!;
        c.drawRect(r, ink);
      }
      return;
    }
    final dot = region(size, 1, i);
    final ink = Paint()..isAntiAlias = false;
    if (scene == 2) {
      final p = i ~/ 4;
      final card = region(size, 2, 0);
      ink.color = p.isEven ? const Color(0xff103556) : const Color(0xff508d9e);
      c.drawRect(card, ink);
      ink.color = const Color(0xffbeeacf);
      c.drawRect(
        Rect.fromLTWH(card.left + 12 + (p * 7) % 140, card.top + 20, 128, 120),
        ink,
      );
    }
    ink.color = i.isEven ? const Color(0xffffffff) : const Color(0xff000000);
    c.drawRect(dot, ink);
  }

  HyperBlurAtlasCache? method(String m) => switch (m) {
    'cache5' => patch,
    'mass5' || 'gate5' => gate,
    'adaptive5' => cache,
    _ => null,
  };
  void reset() {
    for (final item in [cache, patch, gate]) {
      item.reset();
    }
    prior?.dispose();
    prior = null;
    actions.clear();
    step = 0;
  }

  void dispose() {
    reset();
    for (final item in [cache, patch, gate]) {
      item.dispose();
    }
  }

  // Read every stored channel before timing. Include a high-contrast
  // edge edit, a burst of rectangular changes, and a long skip sequence.
  Future<List<Object>> check(Size size) async {
    final ref = makeContinuous('box5');
    final sparse = density ? makeContinuous('minimax5') : null;
    final results = <Object>[];
    final w = size.width.round(), h = size.height.round();
    for (int i = 0; i < 30; i++) {
      final scene = density
          ? (i < 16 ? 4 : 5)
          : i < 12
          ? 1
          : 2;
      if (density && i == 16) reset();
      final r = i >= 28
          ? Rect.fromLTWH(w - 1.0, h - 1.0, 1, 1)
          : region(size, scene, i);
      final image = render(w, h, (c) {
        c.drawColor(const Color(0xff000000), BlendMode.src);
        paint(c, size, scene, density ? i : math.min(i, 27));
        if (!density && i == 28)
          c.drawRect(r, Paint()..color = const Color(0xffffffff));
      });
      Future<Uint8List> read(HyperBlurAtlas a) async {
        final bytes = (await a.image.toByteData())!.buffer.asUint8List();
        a.dispose();
        return bytes;
      }

      final full = await read(ref.processImage(image)!);
      final row = <String, Object>{};
      for (final m
          in (density
              ? ['mass5', 'minimax5']
              : ['cache5', 'adaptive5', 'gate5'])) {
        final p = method(m);
        final actual = await read(
          p == null
              ? sparse!.processImage(image)!
              : density
              ? p.updateRegions(image, dots(size, scene))!
              : p.update(image, damage: r)!,
        );
        int max = 0, sum = 0;
        if (actual.length != full.length)
          throw StateError('Mismatched grid size');
        for (int j = 0; j < actual.length; j++) {
          final delta = (actual[j] - full[j]).abs();
          sum += delta;
          if (delta > max) max = delta;
        }
        row[m] = [
          p?.lastUpdate?.name ?? 'full',
          p?.pendingBound ?? 0,
          max,
          sum,
          full.length,
          if (density) dots(size, scene).length,
        ];
      }
      results.add(row);
      image.dispose();
    }
    ref.dispose();
    sparse?.dispose();
    reset();
    return results;
  }
}
