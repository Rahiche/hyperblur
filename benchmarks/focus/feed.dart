part of 'main.dart';

class Entry {
  final ui.Image image;
  HyperBlurProfile? rows;
  Entry(this.image);
  void dispose() {
    rows?.dispose();
    image.dispose();
  }
}

// Opaque items are created when they enter or change. A different order,
// a changed chart and a hard replacement all invalidate the affected inputs.
class Feed {
  Feed(this.w, this.h);
  final int w, h;
  late final HyperBlurStream stream;
  late final ui.FragmentShader block;
  final dense = makeContinuous('box5'), sparse = makeContinuous('minimax5');
  final combined = makeContinuous('box5');
  final info = <Object>[];
  final items = <(int, int), Entry>{};
  final visible = <Entry>[];
  int skip = 0, tick = 0, rebuilt = 0;
  Future<void> prepare() async {
    stream = (await HyperBlurStream.create())!;
    if (joined && !combined.enableCombinedFilter()) {
      throw StateError('This run requires Impeller');
    }
    block = HyperBlurShaders.blockProgram!.fragmentShader();
  }

  void reset() {
    for (final e in items.values) {
      e.dispose();
    }
    items.clear();
    visible.clear();
    tick = 0;
  }

  int height(int i) => h * [28, 35, 24, 31, 27][i % 5] ~/ 100 + i % 7;
  ui.Image card(int id, int revision, int pixels) =>
      render(w, pixels, (c) => paintCard(c, id, revision, pixels));

  void paintCard(Canvas c, int id, int revision, int pixels) {
    final text = [
      'Midnight sound',
      'Northbound',
      'Solar field',
      'In the shallows',
      'High country',
      'After hours',
      'Tidal shift',
    ];
    final accent = [
      0xff55dfda,
      0xffda88f5,
      0xffffb957,
      0xff87c8ff,
      0xfface5a5,
      0xffff8267,
      0xff978ff5,
    ];
    final ink = Color(accent[id % 7]);
    final box = Rect.fromLTWH(0, 0, w.toDouble(), pixels.toDouble());
    c.drawColor(const Color(0xff071320), BlendMode.src);
    final r = box.deflate(h * .007);
    c.clipRRect(RRect.fromRectAndRadius(r, Radius.circular(h * .022)));
    c.drawRect(
      box,
      Paint()
        ..shader = ui.Gradient.linear(box.centerLeft, box.centerRight, [
          const Color(0xff172338),
          Color.lerp(ink, Colors.black, .6)!,
        ]),
    );
    final scale = h / 1080;
    c.scale(scale);
    final x = w / scale, y = pixels / scale;
    void label(
      String s,
      double top,
      double size,
      Color color,
      FontWeight weight,
    ) {
      final p = TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(
            color: color,
            fontSize: size,
            fontWeight: weight,
            letterSpacing: .5,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      p.paint(c, Offset(68, top));
      p.dispose();
    }

    label(
      'FIELD NOTES    /    #${100 + id}',
      y * .16,
      23,
      ink,
      FontWeight.w700,
    );
    label(text[id % 7], y * .32, 58, Colors.white, FontWeight.w700);
    label(
      'Signal   ${(123 + id * 61 + revision) % 500}     •     ${(id * 107 + revision) % 400 + 60} km',
      y * .71,
      24,
      const Color(0xffc7d3ed),
      FontWeight.w400,
    );
    c.save();
    c.clipRect(Rect.fromLTWH(x * .42, 0, x * .58, y));
    for (int band = 0; band < 4; band++) {
      final path = Path()..moveTo(x * .42, y);
      for (int j = 0; j <= 120; j++) {
        final t = j / 120;
        final v =
            .47 +
            .115 * band +
            .22 * math.sin(11 * t + id + band * .6 + revision * .08) +
            .086 * math.sin(29 * t + 2 * id + revision * .11);
        path.lineTo(x * (.42 + t * .58), v * y);
      }
      path
        ..lineTo(x, y)
        ..close();
      c.drawPath(
        path,
        Paint()
          ..color = Color.lerp(
            ink,
            const Color(0xff071123),
            band * .22,
          )!.withAlpha(185),
      );
      c.drawPath(
        path,
        Paint()
          ..color = ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    c.restore();
    final bars = Paint()..color = ink;
    for (int j = 0; j < 38; j++) {
      final a = 5 + 13 * math.sin(j * .32 + id + revision * .07).abs();
      final left = x * .32 + j * 4.0;
      c.drawRect(Rect.fromLTWH(left, y * .5 - a, 2, 2 * a), bars);
    }
  }

  void update(int step, int load, {Canvas? target}) {
    final scroll = (step * 9) % (6 * h);
    final pos = scroll <= 3 * h ? scroll : 6 * h - scroll;
    int first = 0;
    skip = pos;
    while (skip >= height(first)) {
      skip -= height(first++);
    }
    visible.clear();
    rebuilt = 0;
    final keys = <(int, int)>{};
    for (int i = first, y = -skip; y < h; i++) {
      final revision = load == 18 || (load == 17 && i == first + 1)
          ? step
          : (i == first + 2 ? (step ~/ 13) * 13 : 0);
      final id = i + ((step ~/ 79) % 2 == 1 && i % 4 == 2 ? 35 : 0);
      if (target != null) {
        target.save();
        target.translate(0, y.toDouble());
        target.clipRect(
          Rect.fromLTWH(0, 0, w.toDouble(), height(i).toDouble()),
          doAntiAlias: false,
        );
        paintCard(target, id, revision, height(i));
        target.restore();
        rebuilt++;
        y += height(i);
        continue;
      }
      final k = (id, revision);
      keys.add(k);
      visible.add(
        items.putIfAbsent(k, () {
          rebuilt++;
          return Entry(card(id, revision, height(i)));
        }),
      );
      y += height(i);
    }
    items.removeWhere((k, e) {
      if (keys.contains(k)) return false;
      e.dispose();
      return true;
    });
  }

  void draw(Canvas c) {
    int y = -skip;
    final paint = Paint()..filterQuality = FilterQuality.none;
    for (final e in visible) {
      c.drawImage(e.image, Offset(0, y.toDouble()), paint);
      y += e.image.height;
    }
  }

  ui.Image pieces(bool all) => stream.strips(
    [for (final e in visible) e.image],
    skip: skip,
    height: h,
    dense: all,
  );
  ui.Image capture() => render(w, h, draw);
  ui.Image profiles() => stream.stack(
    [for (final e in visible) e.rows ??= stream.profile(e.image)],
    skip: skip,
    height: h,
  );

  // No item cache. A cheap regular 4x4 lattice per bin, with the first
  // and last visible scanlines replicated at the viewport's edge.
  ui.Image thin() {
    final x = (w + 31) ~/ 32 + 4, y = (h + 31) ~/ 32 + 4;
    final layer = render(x * 4, y * 4, (c) {
      int top = -skip;
      final ink = Paint()
        ..filterQuality = FilterQuality.low
        ..isAntiAlias = false;
      for (final entry in visible) {
        final img = entry.image;
        final end = top + img.height;
        final lo = math.max(0, top), hi = math.min(h, end);
        final cropped = Rect.fromLTRB(
          0,
          (lo - top).toDouble(),
          w.toDouble(),
          (hi - top).toDouble(),
        );
        void band(int l, int r, double u, double v) {
          c.drawImageRect(
            img,
            Rect.fromLTRB(u, cropped.top, v, cropped.bottom),
            Rect.fromLTRB(l / 8 + 8, lo / 8 + 8, r / 8 + 8, hi / 8 + 8),
            ink,
          );
          for (final first in [true, false]) {
            if (first ? lo != 0 : hi != h) continue;
            final sy = first ? cropped.top : cropped.bottom - 1;
            c.drawImageRect(
              img,
              Rect.fromLTRB(u, sy, v, sy + 1),
              Rect.fromLTRB(
                l / 8 + 8,
                first ? 0 : hi / 8 + 8,
                r / 8 + 8,
                first ? 8 : y * 4.0,
              ),
              ink,
            );
          }
        }

        band(-64, 0, 0, 1);
        band(0, w, 0, w.toDouble());
        band(w, x * 32 - 64, w - 1.0, w.toDouble());
        top = end;
      }
    });
    block
      ..setFloat(0, x * 4.0)
      ..setFloat(1, y * 4.0)
      ..setFloat(2, 4)
      ..setFloat(3, 0)
      ..setFloat(4, 0)
      ..setFloat(5, 0)
      ..setFloat(6, 0);
    block.setImageSampler(0, layer, filterQuality: FilterQuality.low);
    final grid = render(
      x,
      y,
      (c) => c.drawRect(
        Rect.fromLTWH(0, 0, x.toDouble(), y.toDouble()),
        Paint()..shader = block,
      ),
    );
    layer.dispose();
    return grid;
  }

  HyperBlurAtlas filter(ui.Image grid) {
    final a = dense.filterReduced(grid, sourceWidth: w, sourceHeight: h)!;
    grid.dispose();
    return a;
  }

  Future<void> check() async {
    for (final step in [
      0,
      1,
      2,
      3,
      12,
      13,
      14,
      29,
      30,
      31,
      78,
      79,
      80,
      157,
      158,
      159,
    ]) {
      update(step, 17);
      final full = capture();
      final ref = dense.reduceImage(full)!;
      final bytes = (await ref.toByteData())!;
      final row = <String, Object>{
        'step': step,
        'skip': skip,
        'rebuilt': rebuilt,
      };
      final blurred = filter(ref);
      final a = (await blurred.image.toByteData())!;
      for (final kv in {
        if (strips) 'strip': pieces(false),
        if (strips) 'all': pieces(true),
        'rows': profiles(),
        'thin': thin(),
        'mirror': stream.mirror(full),
        'minimax': sparse.reduceImage(full)!,
      }.entries) {
        final raw = (await kv.value.toByteData())!;
        final test = filter(kv.value);
        final b = (await test.image.toByteData())!;
        List<int> diff(ByteData a, ByteData b) {
          int sum = 0, peak = 0;
          for (int i = 0; i < a.lengthInBytes; i++) {
            if (i % 4 == 3) continue;
            final err = (a.getUint8(i) - b.getUint8(i)).abs();
            sum += err;
            peak = math.max(peak, err);
          }
          return [peak, sum, a.lengthInBytes ~/ 4 * 3];
        }

        row[kv.key] = [...diff(bytes, raw), ...diff(a, b)];
        test.dispose();
      }
      if (joined) {
        final test = combined.processImage(full)!;
        final b = (await test.image.toByteData())!;
        int peak = 0, total = 0;
        if (b.lengthInBytes != a.lengthInBytes) throw StateError('Atlas size');
        for (int i = 0; i < a.lengthInBytes; i++) {
          if (i % 4 == 3) continue;
          final delta = (a.getUint8(i) - b.getUint8(i)).abs();
          peak = math.max(peak, delta);
          total += delta;
        }
        row['combined'] = [peak, total, a.lengthInBytes ~/ 4 * 3];
        test.dispose();
      }
      info.add(row);
      blurred.dispose();
      full.dispose();
    }
    reset();
  }
}
