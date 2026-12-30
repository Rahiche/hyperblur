import 'package:flutter_test/flutter_test.dart';
import 'package:hyperblur/hyperblur.dart';

import 'blend_test.dart' show image;

void main() {
  testWidgets('Arbitrary item boundaries, reorder, edits and viewport guards', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final r = await HyperBlurStream.create();
      if (r == null) return; // Legacy Flutter cannot set the filter mode.
      await HyperBlurShaders.warmUp(strict: true);
      const w = 71, h = 53;
      final cards = <HyperBlurProfile>[];
      int pixel(int id, int x, int y) =>
          (id * 63 + 7 * x + 23 * y + x * y) % 256;
      for (final (i, height) in [19, 1, 48, 63].indexed) {
        final src = await image(w, height, (x, y) => pixel(i, x, y));
        cards.add(r.profile(src));
        src.dispose();
      }
      final pipeline = HyperBlurAtlasPipeline.continuous(levels: 5);
      for (final order in [
        [0, 1, 2, 3],
        [2, 1, 0, 3],
        [1, 0, 3],
      ]) {
        final stack = [for (final i in order) cards[i]];
        for (final skip in [0, stack.first.height - 1]) {
          final grid = r.stack(stack, skip: skip, height: h);
          expect((grid.width, grid.height), (7, 6));
          final bytes = (await grid.toByteData())!;
          for (int j = 0; j < grid.height; j++) {
            for (int i = 0; i < grid.width; i++) {
              int total = 0;
              for (int dy = 0; dy < 32; dy++) {
                int y = ((j - 2) * 32 + dy).clamp(0, h - 1) + skip;
                int n = 0;
                while (y >= stack[n].height) {
                  y -= stack[n++].height;
                }
                for (int dx = 0; dx < 32; dx++) {
                  final x = ((i - 2) * 32 + dx).clamp(0, w - 1);
                  total += pixel(order[n], x, y);
                }
              }
              expect(
                bytes.getUint8((j * grid.width + i) * 4),
                closeTo(total / 1024, 2),
              );
            }
          }
          final atlas = pipeline.filterReduced(
            grid,
            sourceWidth: w,
            sourceHeight: h,
          )!;
          grid.dispose();
          expect(atlas.image.height, 30);
          atlas.dispose();
        }
      }
      expect(() => r.stack([], height: h), throwsArgumentError);
      expect(() => r.stack(cards, skip: 19, height: h), throwsArgumentError);
      expect(() => r.stack(cards, height: 200), throwsArgumentError);
      final narrow = await image(w - 1, h, (x, y) => 0);
      final other = r.profile(narrow);
      narrow.dispose();
      expect(() => r.stack([...cards, other], height: h), throwsArgumentError);
      other.dispose();
      for (final card in cards) {
        card.dispose();
      }
      expect(() => r.stack(cards, height: h), throwsStateError);
      pipeline.dispose();
      r.dispose();
      r.dispose();
    });
  });

  testWidgets('Row ownership splits 2x2 footprints at arbitrary seams', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final s = await HyperBlurStream.create();
      if (s == null) return;
      const w = 79, h = 47;
      int pixel(int x, int y) => (y * 31 + x * 13 + x * y) % 256;
      final images = [
        await image(w, 9, pixel),
        await image(w, 1, (x, y) => pixel(x, 9)),
        await image(w, 53, (x, y) => pixel(x, 10 + y)),
      ];
      expect(() => s.strips(images, height: 64), throwsArgumentError);
      for (final skip in [0, 1, 2, 8]) {
        final full = await image(w, h, (x, y) => pixel(x, y + skip));
        for (final dense in [false, true]) {
          final fromPieces = s.strips(
            images,
            skip: skip,
            height: h,
            dense: dense,
          );
          final a = (await fromPieces.toByteData())!;
          final single = dense ? s.strips([full], height: h) : s.mirror(full);
          final b = (await single.toByteData())!;
          for (int i = 0; i < b.lengthInBytes; i++) {
            expect(
              a.getUint8(i),
              closeTo(b.getUint8(i), 2),
              reason: 'skip=$skip dense=$dense i=$i',
            );
          }
          fromPieces.dispose();
          single.dispose();
        }
        full.dispose();
      }
      for (final i in images) {
        i.dispose();
      }
      s.dispose();
    });
  });

  testWidgets('Mirror crop clamps to visible pixels and forgets prior frames', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final r = await HyperBlurStream.create();
      if (r == null) return;
      for (final k in [1, 0, 1]) {
        final src = await image(
          83,
          70,
          (x, y) =>
              x < 4 || y < 7 || x >= 74 || y >= 61 ? 255 : (x - 4 + y - 7) * k,
        );
        expect(() => r.mirror(src, x: -1), throwsArgumentError);
        expect(() => r.mirror(src, y: 20, height: 51), throwsArgumentError);
        final grid = r.mirror(src, x: 4, y: 7, width: 70, height: 54);
        src.dispose();
        final bytes = (await grid.toByteData())!;
        for (int j = 0; j < 6; j++) {
          for (int i = 0; i < 7; i++) {
            int sum = 0;
            for (int d = 0; d < 32; d++) {
              sum +=
                  ((i - 2) * 32 + d).clamp(0, 69) +
                  ((j - 2) * 32 + d).clamp(0, 53);
            }
            expect(bytes.getUint8((j * 7 + i) * 4), closeTo(k * sum / 32, 2));
          }
        }
        grid.dispose();
      }
      r.dispose();
      final src = await image(1, 1, (x, y) => 0);
      expect(() => r.profile(src), throwsStateError);
      src.dispose();
    });
  });
}
