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
        expect(
          () => HyperBlurAtlas.fromGuardedImage(
            atlas.image,
            sourceWidth: 1025,
            sourceHeight: 801,
            sigmas: [48],
          ),
          throwsArgumentError,
        );
        final clone = HyperBlurAtlas.fromGuardedImage(
          atlas.image.clone(),
          sourceWidth: w,
          sourceHeight: h,
          sigmas: levels,
        );
        expect(clone.sigmas, levels);
        expect(clone.sourceSize, atlas.sourceSize);
        clone.dispose();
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
        for (final (n, gaussian) in [
          for (final size in [4, 5, 7])
            for (final target in [false, true]) (size, target),
        ]) {
          final pipeline = HyperBlurAtlasPipeline.continuous(
            levels: n,
            truncatedGaussian: gaussian,
          );
          if (gaussian) {
            final other = HyperBlurAtlasPipeline.continuous(levels: n);
            expect(pipeline.sigmas[1], isNot(other.sigmas[1]));
            other.dispose();
          }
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
  testWidgets(
    'Two-pass dense reduction covers one-pixel combs and partial tiles',
    (tester) async {
      await tester.runAsync(() async {
        await HyperBlurShaders.warmUp(strict: true);
        const w = 203, h = 165;
        final a = HyperBlurAtlasPipeline([64], dense: true);
        final b = HyperBlurAtlasPipeline(
          [64],
          dense: true,
          bilinearReduction: true,
        );
        for (int phase = 0; phase < 4; phase++) {
          final recorder = ui.PictureRecorder();
          final c = ui.Canvas(recorder);
          c.drawColor(const ui.Color(0xff000000), ui.BlendMode.src);
          final ink = ui.Paint()
            ..isAntiAlias = false
            ..color = const ui.Color(0xffffffff);
          for (int x = phase; x < w; x += 4) {
            c.drawRect(ui.Rect.fromLTWH(x.toDouble(), 0, 1, h.toDouble()), ink);
          }
          final picture = recorder.endRecording();
          final img = await picture.toImage(w, h);
          picture.dispose();
          final ref = a.reduceImage(img)!;
          final actual = b.reduceImage(img)!;
          final x = (await actual.toByteData())!, y = (await ref.toByteData())!;
          expect(actual.width, 11);
          expect(actual.height, 10);
          expect(x.lengthInBytes, y.lengthInBytes);
          for (int i = 0; i < x.lengthInBytes; i++) {
            expect(
              x.getUint8(i),
              closeTo(y.getUint8(i), 2),
              reason:
                  'index=$i offset=$phase linear=${b.usedBilinearReduction}',
            );
          }
          expect(x.getUint8((3 * actual.width + 3) * 4), closeTo(64, 1));
          actual.dispose();
          ref.dispose();
          img.dispose();
        }
        a.dispose();
        b.dispose();
      });
    },
  );

  testWidgets(
    'Eight-bin overlap keeps the bar pattern stable during translation',
    (tester) async {
      await tester.runAsync(() async {
        await HyperBlurShaders.warmUp(strict: true);
        const size = ui.Rect.fromLTWH(0, 0, 1024, 96);
        for (final overlap in HyperBlurOverlap.values) {
          final pipeline = HyperBlurAtlasPipeline.continuous(
            levels: 5,
            bilinearReduction: true,
            overlap: overlap,
          );
          final values = <int>[];
          for (final shift in [0, 16]) {
            final r = ui.PictureRecorder();
            final c = ui.Canvas(r)
              ..drawColor(const ui.Color(0xff000000), ui.BlendMode.src);
            final white = ui.Paint()
              ..color = const ui.Color(0xffffffff)
              ..isAntiAlias = false;
            for (int i = -7; i < 7; i++) {
              final left = 512.0 + 32 * i + shift + (i >= 0 ? 16 : 0);
              c.drawRect(ui.Rect.fromLTWH(left, 0, 16, 96), white);
            }
            final raw = r.endRecording();
            final image = await raw.toImage(1024, 96);
            final atlas = pipeline.processImage(image)!;
            final t = ui.PictureRecorder();
            atlas.drawLevel(ui.Canvas(t), 0, size);
            final pic = t.endRecording();
            final out = await pic.toImage(1024, 96);
            final data = (await out.toByteData())!;
            values.add(data.getUint8((48 * 1024 + 512 + shift) * 4));
            expect(data.getUint8((48 * 1024 + 512 + shift) * 4 + 3), 255);
            out.dispose();
            pic.dispose();
            atlas.dispose();
            image.dispose();
            raw.dispose();
          }
          final change = (values[0] - values[1]).abs();
          if (overlap == HyperBlurOverlap.none ||
              !pipeline.usedBilinearReduction) {
            expect(change, closeTo(31, 3));
          } else {
            expect(change, lessThan(5));
            expect(values[0], closeTo(113, 3));
          }
          pipeline.dispose();
        }
      });
    },
  );
}
