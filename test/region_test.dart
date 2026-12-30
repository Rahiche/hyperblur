import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperblur/hyperblur.dart';

void main() {
  testWidgets(
    'Local atlas preserves phase, support, clipping and partial tiles',
    (tester) async {
      await tester.runAsync(() async {
        await HyperBlurShaders.warmUp(strict: true);
        const w = 1601, h = 1155;
        final r = ui.PictureRecorder();
        final canvas = ui.Canvas(r);
        // Thin lines, asymmetric edges and a bright final partial tile.
        canvas.drawColor(const ui.Color(0xff3e7bbc), ui.BlendMode.src);
        for (int k = 0; k < 700; k++) {
          canvas.drawRect(
            ui.Rect.fromLTWH(
              (k * 83 % w).toDouble(),
              (k * 61 % h).toDouble(),
              k % 3 == 0 ? 1 : 39,
              144,
            ),
            ui.Paint()
              ..color = ui.Color(0xff000000 | ((k * 891239) % 0xffffff)),
          );
        }
        canvas.drawRect(
          const ui.Rect.fromLTWH(1600, 0, 1, 1155),
          ui.Paint()..color = const ui.Color(0xffff00ff),
        );
        final picture = r.endRecording();
        final input = await picture.toImage(w, h);
        picture.dispose();

        Future<ByteData> draw(HyperBlurAtlas atlas, int mode) async {
          final rec = ui.PictureRecorder();
          final c = ui.Canvas(rec);
          const dest = ui.Rect.fromLTWH(0, 0, 1601, 1155);
          if (mode == 0) {
            atlas.drawLevel(c, 4, dest);
          } else if (mode == 1) {
            atlas.drawRegions(c, dest, [(bounds: dest, level: 0)]);
          } else {
            atlas.drawOpaqueRegions(c, dest, [(bounds: dest, sigma: 83.0)]);
          }
          final pic = rec.endRecording();
          final out = await pic.toImage(w, h);
          final data = (await out.toByteData())!;
          pic.dispose();
          out.dispose();
          return data;
        }

        for (final pipeline in [
          HyperBlurAtlasPipeline.continuous(levels: 5),
          HyperBlurAtlasPipeline.continuous(levels: 5, bilinearReduction: true),
          HyperBlurAtlasPipeline.continuous(
            levels: 5,
            overlap: HyperBlurOverlap.fitted,
          ),
          HyperBlurAtlasPipeline.continuous(levels: 5, dense: false),
          HyperBlurAtlasPipeline.experimental(),
          HyperBlurAtlasPipeline.experimental(
            pattern: HyperBlurSparsePattern.eight,
          ),
        ]) {
          expect(
            () => pipeline.processRegion(input, ui.Rect.zero),
            throwsArgumentError,
          );
          expect(
            () => pipeline.processRegion(
              input,
              const ui.Rect.fromLTWH(1800, 30, 1, 1),
            ),
            throwsArgumentError,
          );
          final full = pipeline.processImage(input)!;
          const cases = [
            ui.Rect.fromLTWH(0, 0, 1601, 126),
            ui.Rect.fromLTWH(733, 511, 129, 80),
            ui.Rect.fromLTWH(1393, 901, 330, 420),
          ];
          for (int mode = 0; mode < cases.length; mode++) {
            final region = cases[mode].intersect(full.coverage);
            final crop = pipeline.processRegion(input, cases[mode])!;
            expect(crop.coverage, region);
            expect(crop.image.height, lessThan(full.image.height));
            final ref = await draw(full, mode);
            final actual = await draw(crop, mode);
            int worst = 0;
            for (int y = region.top.toInt() - 1; y <= region.bottom; y++) {
              if (y < 0 || y >= h) continue;
              for (int x = region.left.toInt() - 1; x <= region.right; x++) {
                if (x < 0 || x >= w) continue;
                final i = (y * w + x) * 4;
                if (x < region.left ||
                    y < region.top ||
                    x >= region.right ||
                    y >= region.bottom) {
                  expect(actual.getUint8(i + 3), 0);
                } else {
                  for (int c = 0; c < 4; c++) {
                    final error = (actual.getUint8(i + c) - ref.getUint8(i + c))
                        .abs();
                    if (error > worst) worst = error;
                  }
                }
              }
            }
            expect(
              worst,
              lessThanOrEqualTo(2),
              reason: '$region / ${pipeline.usedSparsePattern}',
            );
            crop.dispose();
          }
          full.dispose();
          pipeline.dispose();
        }
        input.dispose();
      });
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
