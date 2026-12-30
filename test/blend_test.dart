import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperblur/hyperblur.dart';

Future<ui.Image> image(int w, int h, int Function(int, int) value) async {
  final recorder = ui.PictureRecorder();
  final c = ui.Canvas(recorder);
  final paint = ui.Paint()..isAntiAlias = false;
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final v = value(x, y);
      paint.color = ui.Color(0xff000000 | (v * 0x010101));
      c.drawRect(ui.Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1), paint);
    }
  }
  final picture = recorder.endRecording();
  final result = await picture.toImage(w, h);
  picture.dispose();
  return result;
}

void main() {
  testWidgets(
    'Project the clamped composite including partial cells and guards',
    (tester) async {
      await tester.runAsync(() async {
        const w = 73, h = 45;
        int sample(int x, int y) => (x * 19 + 7 * y) % 256;
        final a = await image(w, h, sample);
        final b = await image(w, h, (x, y) => 255 - sample(x, y));
        final mask = await image(4, 3, (x, y) => (x * 87 + y * 111) % 256);
        await expectLater(HyperBlurBlend.prepare(a, mask), throwsArgumentError);
        final blend = await HyperBlurBlend.prepare(a, b);
        expect((blend.maskWidth, blend.maskHeight), (4, 3));
        expect(() => blend.update(a), throwsArgumentError);
        a.dispose();
        b.dispose();
        final grid = blend.reduce(mask);
        final bytes = (await grid.toByteData())!;
        final recorder = ui.PictureRecorder();
        blend.drawBackground(ui.Canvas(recorder), mask);
        final picture = recorder.endRecording();
        final full = await picture.toImage(w, h);
        picture.dispose();
        final src = (await full.toByteData())!;
        expect((grid.width, grid.height), (7, 6));
        for (int j = 0; j < grid.height; j++) {
          for (int i = 0; i < grid.width; i++) {
            int sum = 0;
            for (int y = 0; y < 32; y++) {
              for (int x = 0; x < 32; x++) {
                final u = ((i - 2) * 32 + x).clamp(0, w - 1);
                final v = ((j - 2) * 32 + y).clamp(0, h - 1);
                sum += src.getUint8((v * w + u) * 4);
              }
            }
            expect(
              bytes.getUint8((j * grid.width + i) * 4),
              closeTo(sum / 1024, 4),
              reason: 'cell $i,$j',
            );
          }
        }
        full.dispose();
        final filter = HyperBlurAtlasPipeline.continuous(levels: 5);
        expect(
          () => filter.filterReduced(grid, sourceWidth: 1, sourceHeight: h),
          throwsArgumentError,
        );
        final fromGrid = filter.filterReduced(
          grid,
          sourceWidth: w,
          sourceHeight: h,
        )!;
        final atlas = blend.update(mask);
        blend.dispose();
        blend.dispose();
        expect(() => blend.update(mask), throwsStateError);
        filter.dispose();
        expect(
          filter.filterReduced(grid, sourceWidth: w, sourceHeight: h),
          isNull,
        );
        grid.dispose();
        mask.dispose();
        expect(
          (await atlas.image.toByteData())!.buffer.asUint8List(),
          (await fromGrid.image.toByteData())!.buffer.asUint8List(),
        );
        fromGrid.dispose();
        atlas.dispose();
      });
    },
  );
  testWidgets(
    'Opposite subcell stripes have equal 8px means but different products',
    (tester) async {
      await tester.runAsync(() async {
        final a = await image(32, 32, (x, y) => x % 8 < 4 ? 255 : 0);
        final b = await image(32, 32, (x, y) => x % 8 < 4 ? 0 : 255);
        final blend = await HyperBlurBlend.prepare(a, b);
        for (final sign in [0, 1]) {
          final m = await image(2, 2, (x, y) => x == sign ? 255 : 0);
          final grid = blend.reduce(m);
          final bytes = (await grid.toByteData())!;
          expect(
            bytes.getUint8(4 * (2 * 5 + 2)),
            closeTo(127.5 + (sign == 0 ? -1 : 1) * 255 / 16, 2),
          );
          grid.dispose();
          m.dispose();
        }
        blend.dispose();
        a.dispose();
        b.dispose();
      });
    },
  );
}
