import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperblur/hyperblur.dart';

Future<ui.Image> scene(List<ui.Rect> rects, {int w = 397, int h = 269}) async {
  final recording = ui.PictureRecorder();
  final c = ui.Canvas(recording);
  c.drawColor(const ui.Color(0xff000000), ui.BlendMode.src);
  for (int i = 0; i < rects.length; i++) {
    c.drawRect(
      rects[i],
      ui.Paint()
        ..isAntiAlias = false
        ..blendMode = ui.BlendMode.src
        ..color = ui.Color(i.isEven ? 0xffffffff : 0x80600020),
    );
  }
  final picture = recording.endRecording();
  final input = await picture.toImage(w, h);
  picture.dispose();
  return input;
}

Future<Uint8List> read(HyperBlurAtlas a) async {
  final data = (await a.image.toByteData())!.buffer.asUint8List();
  a.dispose();
  return data;
}

void main() {
  test('Ideal bound follows the border clamp and the chosen scale bank', () {
    expect(() => HyperBlurAtlasCache(tolerance: double.nan), throwsRangeError);
    for (final levels in [4, 5, 7]) {
      final cache = HyperBlurAtlasCache(levels: levels);
      double influence(ui.Rect r) =>
          cache.influence(r, width: 397, height: 269);
      expect(influence(ui.Rect.zero), 0);
      expect(influence(const ui.Rect.fromLTWH(0, 0, 397, 269)), 255);
      expect(influence(const ui.Rect.fromLTWH(0, 0, 1, 1)), greaterThan(100));
      expect(
        influence(const ui.Rect.fromLTWH(396, 268, 1, 1)),
        greaterThan(100),
      );
      expect(
        influence(const ui.Rect.fromLTWH(64, 64, 8, 8)),
        inInclusiveRange(.9, 1),
      );
      expect(
        influence(const ui.Rect.fromLTWH(64, 64, 8.1, 8.1)),
        greaterThan(1),
      );
      cache.dispose();
    }
  });
  testWidgets('Updates include erased pixels and odd clamped edges', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await HyperBlurShaders.warmUp(strict: true);
      final cache = HyperBlurAtlasCache(incremental: true);
      final ref = HyperBlurAtlasPipeline.continuous(
        levels: 5,
        bilinearReduction: true,
      );
      final rects = <ui.Rect>[];
      final random = math.Random(379);
      for (final rect in [
        const ui.Rect.fromLTWH(40, 60, 100, 90),
        const ui.Rect.fromLTWH(0, 0, 1, 1),
        const ui.Rect.fromLTWH(396, 268, 1, 1),
        const ui.Rect.fromLTWH(0, 220, 110, 49),
        const ui.Rect.fromLTWH(338, 0, 59, 40),
        for (int i = 0; i < 16; i++)
          ui.Rect.fromLTWH(
            random.nextInt(397).toDouble(),
            random.nextInt(269).toDouble(),
            48,
            37,
          ),
      ]) {
        rects.add(rect);
        final input = await scene(rects);
        final got = await read(cache.update(input, damage: rect)!);
        expect(
          cache.lastUpdate,
          rects.length == 1 ? HyperBlurUpdate.full : HyperBlurUpdate.patch,
        );
        final want = await read(ref.processImage(input)!);
        // Normalized coordinates on a cropped intermediate can round
        // differently from those on a full-width intermediate.
        expect(got.length, want.length);
        final peak = Iterable<int>.generate(
          got.length,
          (i) => (got[i] - want[i]).abs(),
        ).reduce(math.max);
        expect(peak, lessThanOrEqualTo(1), reason: 'after $rect');
        input.dispose();
      }
      cache.dispose();
      ref.dispose();
    });
  });
  testWidgets(
    'A growing union forces refresh and caller handles survive reset',
    (tester) async {
      await tester.runAsync(() async {
        await HyperBlurShaders.warmUp(strict: true);
        for (final incremental in [false, true]) {
          final cache = HyperBlurAtlasCache(
            tolerance: 1,
            incremental: incremental,
          );
          final base = await scene([]);
          final first = cache.update(base, damage: ui.Rect.zero)!;
          expect(cache.lastUpdate, HyperBlurUpdate.full);
          base.dispose();
          const a = ui.Rect.fromLTWH(64, 64, 8, 8);
          const b = ui.Rect.fromLTWH(180, 64, 8, 8);
          final single = await scene([a]);
          for (int i = 0; i < 40; i++) {
            cache
                .update(single, damage: i.isEven ? a : ui.Rect.zero)!
                .dispose();
            expect(cache.pendingBound, inInclusiveRange(.9, 1));
            expect(cache.lastUpdate, HyperBlurUpdate.reuse);
          }
          single.dispose();
          final pair = await scene([a, b]);
          final result = await read(cache.update(pair, damage: b)!);
          expect(
            cache.lastUpdate,
            incremental ? HyperBlurUpdate.patch : HyperBlurUpdate.full,
          );
          expect(cache.pendingBound, 0);
          expect(await read(cache.update(pair)!), orderedEquals(result));
          expect(cache.lastUpdate, HyperBlurUpdate.full);
          cache.reset();
          expect(cache.lastUpdate, isNull);
          cache.update(pair, damage: ui.Rect.zero)!.dispose();
          expect(cache.lastUpdate, HyperBlurUpdate.full);
          pair.dispose();
          final resized = await scene([], w: 398);
          cache.update(resized, damage: ui.Rect.zero)!.dispose();
          expect(cache.lastUpdate, HyperBlurUpdate.full);
          cache.dispose();
          expect(cache.update(resized), isNull);
          resized.dispose();
          expect(await read(first), isNot(orderedEquals(result)));
        }
      });
    },
  );
  testWidgets(
    'Every shifted group counts, repeated and far edits do not accumulate',
    (tester) async {
      await tester.runAsync(() async {
        await HyperBlurShaders.warmUp(strict: true);
        const a = ui.Rect.fromLTWH(100, 35, 8, 16);
        const b = ui.Rect.fromLTWH(228, 35, 8, 16);
        const c = ui.Rect.fromLTWH(128, 35, 1, 1);
        final dark = await scene([]);
        final lit = await scene([a, b]);
        for (final levels in [4, 5, 7]) {
          final p = HyperBlurAtlasCache(levels: levels, tolerance: 2);
          p.update(dark)!.dispose();
          for (int i = 0; i < 5; i++) {
            p.updateRegions(lit, [a, a, b])!.dispose();
            expect(p.lastUpdate, HyperBlurUpdate.reuse);
            expect(p.pendingBound, 255 / 128);
          }
          p.update(lit, damage: ui.Rect.zero)!.dispose();
          expect(p.pendingBound, 255 / 128);
          // Columns 3 and 4 lie on opposite sides of an aligned 4-cell
          // boundary, yet a sliding window contains both.
          p.updateRegions(lit, [c])!.dispose();
          expect(p.lastUpdate, HyperBlurUpdate.full);
          expect(p.pendingBound, 0);
          p.updateRegions(lit, [const ui.Rect.fromLTWH(0, 0, 1, 1)])!.dispose();
          expect(p.lastUpdate, HyperBlurUpdate.full);
          p
              .update(lit, damage: const ui.Rect.fromLTWH(100, 35, 6, 6))!
              .dispose();
          expect(p.lastUpdate, HyperBlurUpdate.reuse);
          p.updateRegions(lit, [
            const ui.Rect.fromLTWH(128, 35, 8, 16),
          ])!.dispose();
          expect(p.lastUpdate, HyperBlurUpdate.full);
          p.updateRegions(lit, [a, b])!.dispose();
          p.update(lit, damage: c)!.dispose();
          expect(p.lastUpdate, HyperBlurUpdate.full);
          expect(
            () => p.updateRegions(lit, [
              const ui.Rect.fromLTWH(double.nan, 1, 1, 1),
            ]),
            throwsArgumentError,
          );
          expect(p.lastUpdate, isNull);
          p.dispose();
        }
        dark.dispose();
        lit.dispose();
      });
    },
  );
}
