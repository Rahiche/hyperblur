part of 'main.dart';

// All methods display the same two opaque full-size textures with the
// same animated, bilinearly interpolated vertex field.
class Wipe {
  final int w, h;
  late ui.Image a, b;
  late HyperBlurBlend pair;
  late ui.FragmentShader maskProgram, means;
  ui.FragmentShader? direct;
  final dense = makeContinuous('box5');
  late ui.Image a32, b32, a8, b8;
  final info = <String, Object>{};
  Wipe(this.w, this.h);

  Future<void> prepare({bool stress = false, bool fine = false}) async {
    maskProgram = (await ui.FragmentProgram.fromAsset(
      'wipe.frag',
    )).fragmentShader();
    means = (await ui.FragmentProgram.fromAsset('means.frag')).fragmentShader();
    if (confirm)
      direct = (await ui.FragmentProgram.fromAsset(
        'direct.frag',
      )).fragmentShader();
    final generator = scenes.fragmentShader();
    ui.Image layer(double index) => render(w, h, (c) {
      if (stress) {
        final ink = Paint()..isAntiAlias = false;
        c.drawColor(index == 0 ? Colors.black : Colors.white, BlendMode.src);
        ink.color = index == 0 ? Colors.white : Colors.black;
        for (int x = 0; x < w; x += 64) {
          for (final dx
              in (fine ? [0, 8, 16, 24, 36, 44, 52, 60] : [0, 48, 8, 56])) {
            c.drawRect(
              Rect.fromLTWH((x + dx).toDouble(), 0, 4, h.toDouble()),
              ink,
            );
          }
        }
        return;
      }
      generator
        ..setFloat(0, w.toDouble())
        ..setFloat(1, h.toDouble())
        ..setFloat(2, 1)
        ..setFloat(3, index);
      c.drawRect(
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        Paint()..shader = generator,
      );
    });
    a = layer(0);
    b = layer(2);
    generator.dispose();
    await a.toByteData();
    await b.toByteData();
    final t = Stopwatch()..start();
    pair = await HyperBlurBlend.prepare(a, b);
    final field = mask(0, 0);
    final ready = pair.reduce(field);
    await ready.toByteData();
    info['setupUs'] = t.elapsedMicroseconds;
    info['grid'] = [ready.width, ready.height];
    ready.dispose();
    field.dispose();
    a32 = dense.reduceImage(a)!;
    b32 = dense.reduceImage(b)!;
    final block = HyperBlurShaders.blockProgram!.fragmentShader();
    ui.Image reduce8(ui.Image image) {
      block
        ..setFloat(0, w.toDouble())
        ..setFloat(1, h.toDouble())
        ..setFloat(2, 8)
        ..setFloat(3, 8)
        ..setFloat(4, 0)
        ..setFloat(5, 0)
        ..setFloat(6, 0)
        ..setImageSampler(0, image, filterQuality: ui.FilterQuality.low);
      final x = a32.width * 4, y = a32.height * 4;
      return render(
        x,
        y,
        (c) => c.drawRect(
          Rect.fromLTWH(0, 0, x.toDouble(), y.toDouble()),
          Paint()..shader = block,
        ),
      );
    }

    a8 = reduce8(a);
    b8 = reduce8(b);
    block.dispose();
  }

  ui.Image mask(double time, int style) {
    final x = pair.maskWidth, y = pair.maskHeight;
    maskProgram
      ..setFloat(0, w.toDouble())
      ..setFloat(1, h.toDouble())
      ..setFloat(2, time)
      ..setFloat(3, style.toDouble());
    return render(
      x,
      y,
      (c) => c.drawRect(
        Rect.fromLTWH(0, 0, x.toDouble(), y.toDouble()),
        Paint()..shader = maskProgram,
      ),
    );
  }

  ui.Image coarse(ui.Image field, bool quad) {
    means
      ..setFloat(0, w.toDouble())
      ..setFloat(1, h.toDouble())
      ..setFloat(2, quad ? 4 : 1)
      ..setImageSampler(0, quad ? a8 : a32)
      ..setImageSampler(1, quad ? b8 : b32)
      ..setImageSampler(2, field, filterQuality: ui.FilterQuality.low);
    return render(
      a32.width,
      a32.height,
      (c) => c.drawRect(
        Rect.fromLTWH(0, 0, a32.width.toDouble(), a32.height.toDouble()),
        Paint()..shader = means,
      ),
    );
  }

  HyperBlurAtlas filter(ui.Image reduced) {
    final atlas = dense.filterReduced(
      reduced,
      sourceWidth: w,
      sourceHeight: h,
    )!;
    reduced.dispose();
    return atlas;
  }

  ui.Image capture(ui.Image field) =>
      render(w, h, (c) => pair.drawBackground(c, field));

  ui.Image sparse(ui.Image field) {
    final program = direct!
      ..setFloat(0, w.toDouble())
      ..setFloat(1, h.toDouble())
      ..setFloat(2, 3)
      ..setFloat(3, 0)
      ..setFloat(4, 0)
      ..setImageSampler(0, a, filterQuality: ui.FilterQuality.low)
      ..setImageSampler(1, b, filterQuality: ui.FilterQuality.low)
      ..setImageSampler(2, field, filterQuality: ui.FilterQuality.low);
    return render(
      a32.width,
      a32.height,
      (c) => c.drawRect(
        Rect.fromLTWH(0, 0, a32.width.toDouble(), a32.height.toDouble()),
        Paint()..shader = program,
      ),
    );
  }

  Future<void> check(int style, {bool adjacent = false}) async {
    // Compare both guarded, unfiltered cells and all stored blur strengths.
    final result = <Object>[];
    final previous = <String, List<int>>{};
    for (int i = 0; i < (adjacent ? 32 : 12); i++) {
      final field = mask(i / (adjacent ? 60 : 8), style);
      final full = capture(field);
      final reference = dense.reduceImage(full)!;
      final target = filter(reference.clone());
      final row = <String, Object>{};
      Future<void> inspect(
        String name,
        ui.Image estimate,
        ui.Image expected,
      ) async {
        final actual = (await estimate.toByteData())!,
            ref = (await expected.toByteData())!;
        int peak = 0, sum = 0, sq = 0, step = 0;
        final prior = previous[name] ??= List.filled(ref.lengthInBytes, 0);
        for (int k = 0; k < ref.lengthInBytes; k++) {
          if (k % 4 == 3) continue;
          final d = actual.getUint8(k) - ref.getUint8(k);
          sum += d.abs();
          sq += d * d;
          peak = math.max(peak, d.abs());
          if (i > 0) step = math.max(step, (d - prior[k]).abs());
          prior[k] = d;
        }
        row[name] = [peak, sum, sq, step, ref.lengthInBytes * 3 ~/ 4];
      }

      for (final key in ['project', 'center', 'quad', if (confirm) 'direct']) {
        final grid = key == 'direct'
            ? sparse(field)
            : key == 'project'
            ? pair.reduce(field)
            : coarse(field, key == 'quad');
        await inspect(key, grid, reference);
        final atlas = filter(grid);
        await inspect('${key}Atlas', atlas.image, target.image);
        atlas.dispose();
      }
      field.dispose();
      full.dispose();
      reference.dispose();
      target.dispose();
      result.add(row);
    }
    info[adjacent ? 'adjacent' : 'style$style'] = result;
  }

  void dispose() {
    a.dispose();
    b.dispose();
    a32.dispose();
    b32.dispose();
    a8.dispose();
    b8.dispose();
    pair.dispose();
    maskProgram.dispose();
    means.dispose();
    direct?.dispose();
    dense.dispose();
  }
}
