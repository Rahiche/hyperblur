import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';
import 'package:hyperblur/hyperblur.dart';
import 'cache_test.dart' show scene, read;

void main() {
  test(
    'Bounds charge residual displacement at the peak of the chosen bank',
    () {
      for (final levels in [4, 5, 7]) {
        final c = HyperBlurPanCache(levels: levels);
        expect(c.codesPerPixel, inInclusiveRange(1.94, 1.97));
        c.dispose();
      }
      for (final t in [-1.0, 256.0, double.nan, double.infinity]) {
        expect(() => HyperBlurPanCache(tolerance: t), throwsRangeError);
      }
    },
  );
  testWidgets('Pan reuses the interior only, with independent exposed pixels', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await HyperBlurShaders.warmUp(strict: true);
      final cache = HyperBlurPanCache(tolerance: 2);
      final ref = HyperBlurAtlasPipeline.continuous(
        levels: 5,
        bilinearReduction: true,
      );
      int x = 0, y = 0;
      for (final (i, step) in [
        (0, 0),
        (1, 0),
        (1, 0),
        (-8, 8),
        (0, -1),
        (0, 1),
        (8, 0),
        (400, 0),
        (1, 1),
        (8, 0),
      ].indexed) {
        x += step.$1;
        y += step.$2;
        final input = await scene([
          for (int k = -2; k <= 40; k++)
            ui.Rect.fromLTWH(23.0 * k - x, 54.0 - y, 9, 141),
          // This edge disappears with the first step. It can change on return.
          if (i == 0) const ui.Rect.fromLTWH(0, 0, 1, 269),
        ], w: i == 9 ? 398 : 397);
        final got = await read(cache.update(input, dx: step.$1, dy: step.$2)!);
        final want = await read(ref.processImage(input)!);
        expect(
          cache.reusedRegion.isEmpty,
          [0, 2, 7, 8, 9].contains(i),
          reason: 'step $i',
        );
        expect(
          cache.lastBound,
          [1, 4].contains(i) ? cache.codesPerPixel : 0,
          reason: 'step $i',
        );
        final peak = Iterable.generate(
          got.length,
          (k) => (got[k] - want[k]).abs(),
        ).reduce(math.max);
        expect(
          peak,
          lessThanOrEqualTo(cache.lastBound.ceil() + 2),
          reason: 'step $i',
        );
        input.dispose();
      }
      cache.reset();
      expect(cache.reusedRegion.isEmpty, true);
      cache.dispose();
      final small = await scene([], w: 22, h: 17);
      expect(cache.update(small, dx: 0, dy: 0), isNull);
      small.dispose();
      ref.dispose();
    });
  });
  testWidgets(
    'Interpolated strips survive reversals without integrating drift',
    (tester) async {
      await tester.runAsync(() async {
        await HyperBlurShaders.warmUp(strict: true);
        final ref = HyperBlurAtlasPipeline.continuous(
          levels: 5,
          bilinearReduction: true,
        );
        for (final mode in [
          HyperBlurPanMode.midpoint,
          HyperBlurPanMode.linear,
        ]) {
          final cache = HyperBlurPanCache(mode: mode, tolerance: 8);
          var x = 0, y = 0;
          for (final (dx, dy) in [
            (0, 0),
            (-1, 0),
            (-3, 0),
            (-1, 0),
            (4, 0),
            (1, 0),
            (0, 3),
            (0, -2),
            (0, -1),
            (1, 1),
          ]) {
            x += dx;
            y += dy;
            final frame = await scene([
              for (int i = -1; i <= 6; i++)
                ui.Rect.fromLTWH(64.0 * i - x, 67.0 - y, 33, 120),
              ui.Rect.fromLTWH(16.0 - x, 126.0 - y, 156, 1),
            ]);
            final result = await read(cache.update(frame, dx: dx, dy: dy)!);
            final control = await read(ref.processImage(frame)!);
            final peak = Iterable.generate(
              result.length,
              (i) => (result[i] - control[i]).abs(),
            ).reduce(math.max);
            expect(
              peak,
              lessThanOrEqualTo(cache.lastBound.ceil() + 2),
              reason: '$mode $x $y',
            );
            if (cache.usedBilinearReduction && x == -1 && y == 0) {
              expect(
                cache.lastBound,
                cache.codesPerPixel *
                    (mode == HyperBlurPanMode.linear ? 1.75 : 1),
              );
            }
            if (dx == 1 && dy == 1) expect(cache.reusedRegion.isEmpty, true);
            frame.dispose();
          }
          cache.dispose();
        }
        ref.dispose();
      });
    },
  );
}
