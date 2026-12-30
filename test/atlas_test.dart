import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperblur/hyperblur.dart';

void main() {
  test(
    'Atlas weights have equal phase mass and continuous target variance',
    () {
      for (int n = 48 * 16; n <= 104 * 16; n++) {
        final sigma = n / 16;
        final taps = HyperBlurAtlasPipeline.weights(sigma);
        double second = 0;
        final phases = List.filled(4, 0.0);
        for (int i = -11; i <= 11; i++) {
          final t = taps[i.abs()];
          expect(t, greaterThan(0));
          second += t * i * i;
          phases[i % 4] += t;
        }
        for (final mass in phases) {
          expect(mass, closeTo(.25, 1e-12));
        }
        expect(second, closeTo(sigma * sigma / 1024 - .25, 1e-11));
      }
    },
  );

  test('Atlas rejects unsupported strengths and counts', () {
    for (final levels in <List<double>>[
      [],
      [47.99],
      [104.1],
      [double.nan],
      [double.infinity],
      List.filled(9, 64),
    ]) {
      expect(() => HyperBlurAtlasPipeline(levels), throwsArgumentError);
    }
  });

  testWidgets('Independent strips, clamp, physical scaling and lifetime', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await HyperBlurShaders.warmUp(strict: true);
      const w = 1025, h = 801;
      const rect = ui.Rect.fromLTWH(0, 0, 1025, 801);
      final recording = ui.PictureRecorder();
      final c = ui.Canvas(recording);
      c.drawColor(const ui.Color(0xff000000), ui.BlendMode.src);
      c.drawRect(
        const ui.Rect.fromLTWH(512, 0, 513, 801),
        ui.Paint()..color = const ui.Color(0xffff0000),
      );
      c.drawRect(
        const ui.Rect.fromLTWH(0, 384, 1025, 417),
        ui.Paint()
          ..color = const ui.Color(0xff00ff00)
          ..blendMode = ui.BlendMode.plus,
      );
      final picture = recording.endRecording();
      final input = await picture.toImage(w, h);
      picture.dispose();
      for (final dense in [false, true]) {
        final levels = <double>[48, 56, 64, 72, 80, 88, 96, 104];
        final pipeline = HyperBlurAtlasPipeline(levels, dense: dense);
        final atlas = pipeline.processImage(input)!;
        final other = pipeline.processImage(input)!;
        other.dispose();
        pipeline.dispose();
        expect(pipeline.processImage(input), isNull);
        expect(atlas.image.width, 37);
        expect(atlas.image.height, 240);
        for (int k = 0; k < levels.length; k++) {
          final recorder = ui.PictureRecorder();
          final canvas = ui.Canvas(recorder);
          expect(() => atlas.drawLevel(canvas, 8, rect), throwsRangeError);
          atlas.drawLevel(canvas, k, rect);
          final pic = recorder.endRecording();
          final img = await pic.toImage(w, h);
          pic.dispose();
          final data = (await img.toByteData())!;
          img.dispose();
          int pixel(int x, int y, int ch) =>
              data.getUint8(4 * (y * w + x) + ch);
          bool transition(int v) => v >= 26 && v <= 229;
          final xWidth = List.generate(
            w,
            (i) => pixel(i, 250, 0),
          ).where(transition).length;
          final yWidth = List.generate(
            h,
            (i) => pixel(800, i, 1),
          ).where(transition).length;
          for (final width in [xWidth, yWidth]) {
            expect(
              width,
              closeTo(2.5631 * levels[k], 9),
              reason: 'level $k ($dense): $xWidth/$yWidth',
            );
          }
          expect(pixel(512, 384, 0), closeTo(128, 4));
          expect(pixel(512, 384, 1), closeTo(128, 4));
          expect(pixel(0, 0, 1), lessThan(2));
          expect(pixel(w - 1, h - 1, 1), greaterThan(253));
          expect(pixel(w - 1, h - 1, 3), 255);
        }
        // The batch must sample the same locations and strip as independent
        // draws. Check fractional UVs, nonzero destination and untouched gaps.
        Future<ByteData> draw(bool batch) async {
          const dest = ui.Rect.fromLTWH(12, 6, 998, 765);
          const regions = [
            (level: 0, bounds: ui.Rect.fromLTWH(-30, 20, 1040, 230)),
            (level: 7, bounds: ui.Rect.fromLTWH(110, 305, 1100, 360)),
          ];
          final recorder = ui.PictureRecorder();
          final canvas = ui.Canvas(recorder);
          if (batch) {
            atlas.drawRegions(canvas, dest, regions);
          } else {
            for (final r in regions) {
              canvas.save();
              canvas.clipRect(r.bounds);
              atlas.drawLevel(canvas, r.level, dest);
              canvas.restore();
            }
          }
          final pic = recorder.endRecording();
          final img = await pic.toImage(w, h);
          pic.dispose();
          final data = (await img.toByteData())!;
          img.dispose();
          return data;
        }

        final actual = await draw(true), reference = await draw(false);
        for (int y = 10; y < h; y += 17) {
          for (int x = 20; x < w; x += 17) {
            for (int k = 0; k < 4; k++) {
              final i = 4 * (w * y + x) + k;
              expect(actual.getUint8(i), closeTo(reference.getUint8(i), 2));
            }
          }
        }
        final recorder = ui.PictureRecorder();
        final c = ui.Canvas(recorder);
        expect(
          () => atlas.drawOpaqueRegions(c, rect, [
            (sigma: double.nan, bounds: rect),
          ]),
          throwsRangeError,
        );
        const strength = 68.0;
        atlas.drawOpaqueRegions(c, rect, [(sigma: strength, bounds: rect)]);
        final pic = recorder.endRecording();
        final mixed = await pic.toImage(w, h);
        pic.dispose();
        final bytes = (await mixed.toByteData())!;
        mixed.dispose();
        final span = List.generate(
          w,
          (x) => bytes.getUint8((w * (h ~/ 2) + x) * 4),
        ).where((v) => v >= 26 && v <= 229).length;
        expect(span, closeTo(2.5631 * strength, 6));
        atlas.dispose();
      }
      input.dispose();
    });
  });
  testWidgets(
    'Fitted levels interpolate opaque regions across the whole range',
    (tester) async {
      await tester.runAsync(() async {
        await HyperBlurShaders.warmUp(strict: true);
        expect(
          () => HyperBlurAtlasPipeline.continuous(levels: 6),
          throwsArgumentError,
        );
        const size = ui.Rect.fromLTWH(0, 0, 1024, 512);
        final recording = ui.PictureRecorder();
        final scene = ui.Canvas(recording);
        scene.drawColor(const ui.Color(0xff000000), ui.BlendMode.src);
        scene.drawRect(
          const ui.Rect.fromLTWH(512, 0, 512, 512),
          ui.Paint()..color = const ui.Color(0xffffffff),
        );
        final pattern = recording.endRecording();
        final input = await pattern.toImage(1024, 512);
        pattern.dispose();
        for (final n in [4, 5, 7]) {
          final pipeline = HyperBlurAtlasPipeline.continuous(levels: n);
          expect(pipeline.dense, isTrue);
          final atlas = pipeline.processImage(input)!;
          expect(atlas.sigmas.length, n);
          expect(atlas.sigmas.first, 48);
          expect(atlas.sigmas.last, 104);
          final r = ui.PictureRecorder();
          final c = ui.Canvas(r);
          atlas.drawOpaqueRegions(c, size, [
            for (int i = 0; i <= 56; i++)
              (sigma: 48.0 + i, bounds: ui.Rect.fromLTWH(0, i * 8.0, 1024, 8)),
          ]);
          final pic = r.endRecording();
          final image = await pic.toImage(1024, 512);
          final raw = (await image.toByteData())!;
          for (int i = 0; i <= 56; ++i) {
            int width = 0;
            final row = 4 * 1024 * (i * 8 + 4);
            for (int x = 0; x < 1024; x++) {
              final sample = raw.getUint8(row + x * 4);
              if (sample >= 26 && sample <= 229) width++;
            }
            expect(raw.getUint8(row + 3), 255);
            expect(raw.getUint8(row + 1023 * 4), greaterThan(253));
            expect(width, closeTo(2.5631 * (48 + i), 10), reason: '$n / $i');
          }
          expect(raw.getUint8(4 * 1024 * 500 + 3), 0);
          pic.dispose();
          image.dispose();
          atlas.dispose();
          pipeline.dispose();
        }
        input.dispose();
      });
    },
  );
}
