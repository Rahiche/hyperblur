import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperblur/hyperblur.dart';

void main() {
  test('Rotated Cassini bounds cover the whole antialiased rim', () {
    final rng = math.Random(812);
    int shaded = 0;
    for (int k = 0; k < 250; k++) {
      final r = .5 + rng.nextDouble() * 30;
      final a = k % 7 == 0 ? 0.0 : rng.nextDouble() * 60;
      final theta = rng.nextDouble() * math.pi * 2;
      final scale = .1 + rng.nextDouble() * 2;
      final drop = HyperBlurDrop(
        center: const ui.Offset(-5, 3),
        radius: r,
        halfSeparation: a,
        sigma: 64,
        angle: theta,
      );
      final bounds = drop.bounds(scale);
      for (int i = 0; i < 500; i++) {
        final x = (rng.nextDouble() - .5) * 200,
            y = (rng.nextDouble() - .5) * 100;
        final root = math.sqrt(4 * a * a * x * x + r * r * (4 * a * a + r * r));
        final gx = x * (1 - 2 * a * a / root);
        final sdf =
            (x * x + y * y + a * a - root) *
            .5 /
            math.sqrt(math.max(.00001, gx * gx + y * y));
        if (sdf > 1.8 + .6 * scale) continue;
        shaded++;
        final p = ui.Offset(x, y);
        final point =
            drop.center +
            ui.Offset.fromDirection(theta + p.direction, p.distance);
        if (!bounds.contains(point)) fail('Missed $point at $theta in $bounds');
      }
    }
    expect(shaded, greaterThan(1000));
    const d = HyperBlurDrop(
      center: ui.Offset.zero,
      radius: 8,
      halfSeparation: 0,
      sigma: 64,
      clip: ui.Rect.fromLTWH(0, 0, 2, 4),
    );
    expect(d.bounds(1), d.clip);
    expect(() => d.bounds(0), throwsArgumentError);
    expect(() => d.bounds(double.nan), throwsArgumentError);
    expect(
      () => const HyperBlurDrop(
        center: ui.Offset.zero,
        radius: 0,
        halfSeparation: 2,
        sigma: 64,
      ).bounds(1),
      throwsArgumentError,
    );
  });

  testWidgets('Each frame uses current pixels and retains its own handles', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await HyperBlurShaders.warmUp(strict: true);
      final pipeline = HyperBlurAtlasPipeline.continuous(
        levels: 5,
        bilinearReduction: true,
      );
      int calls = 0;
      HyperBlurLiveFrame capture(int v) => HyperBlurLiveFrame.record(
        pipeline,
        width: 121,
        height: 79,
        paint: (c) {
          calls++;
          c.drawColor(ui.Color(0xff000000 | (v * 0x010101)), ui.BlendMode.src);
        },
      );
      for (final v in [0, 255, 10, 193, 0]) {
        final frame = capture(v);
        expect((frame.background.width, frame.background.height), (121, 79));
        final clone = HyperBlurLiveFrame.fromImage(pipeline, frame.background);
        frame.dispose();
        frame.dispose();
        final b = (await clone.atlas.image.toByteData())!;
        for (int j = 0; j < b.lengthInBytes; j += 4) {
          expect(b.getUint8(j), closeTo(v, 2));
        }
        expect((await clone.background.toByteData())!.getUint8(0), v);
        clone.dispose();
      }
      expect(calls, 5);
      expect(
        () => HyperBlurLiveFrame.record(
          pipeline,
          width: 0,
          height: 1,
          paint: (_) {
            calls++;
          },
        ),
        throwsArgumentError,
      );
      expect(
        () => HyperBlurLiveFrame.record(
          pipeline,
          width: 1,
          height: 1,
          paint: (_) => throw StateError('test'),
        ),
        throwsStateError,
      );
      pipeline.dispose();
      expect(() => capture(1), throwsStateError);
    });
  });

  testWidgets('Bounded and unbounded drops match over a moving background', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await HyperBlurShaders.warmUp(strict: true);
      final painter = await HyperBlurDropPainter.create();
      if (painter == null) {
        return; // Earlier Flutter engines lack filtered samplers.
      }
      const dst = ui.Rect.fromLTWH(3, 5, 267, 173);
      for (final pipeline in [
        HyperBlurAtlasPipeline([64], dense: true),
        HyperBlurAtlasPipeline.continuous(levels: 5),
      ]) {
        for (int k = 0; k < 4; k++) {
          final frame = HyperBlurLiveFrame.record(
            pipeline,
            width: 267,
            height: 173,
            paint: (c) {
              c.drawColor(const ui.Color(0xff172338), ui.BlendMode.src);
              c.drawRect(
                ui.Rect.fromLTWH(k * 22.0, 0, 92, 173),
                ui.Paint()..color = const ui.Color(0xffff9060),
              );
            },
          );
          final drops = [
            HyperBlurDrop(
              center: const ui.Offset(91, 84),
              radius: 14,
              halfSeparation: 13.0 * k,
              sigma: 64,
              angle: k * .84,
            ),
            const HyperBlurDrop(
              center: ui.Offset(260, 132),
              radius: 15,
              halfSeparation: 17,
              sigma: 64,
              angle: 1.25,
            ),
          ];
          Future<List<int>> draw(bool bounded, {bool clear = false}) async {
            final recorder = ui.PictureRecorder();
            final c = ui.Canvas(recorder);
            frame.drawBackground(c, dst);
            if (!clear) {
              painter.draw(c, frame.atlas, dst, drops, bounded: bounded);
            }
            final pic = recorder.endRecording();
            final img = await pic.toImage(280, 190);
            pic.dispose();
            final result = (await img.toByteData())!.buffer.asUint8List();
            img.dispose();
            return result;
          }

          final a = await draw(false),
              b = await draw(true),
              clear = await draw(false, clear: true);
          int worst = 0, diff = 0;
          for (int j = 0; j < a.length; j++) {
            worst = math.max(worst, (a[j] - b[j]).abs());
            if (a[j] != clear[j]) diff++;
          }
          expect(worst, lessThanOrEqualTo(1));
          expect(diff, greaterThan(500));
          frame.dispose();
        }
        pipeline.dispose();
      }
      painter.dispose();
      painter.dispose();
    });
  });

  testWidgets('Combined atlas can fall back without changing the grid', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await HyperBlurShaders.warmUp(strict: true);
      final a = HyperBlurAtlasPipeline.continuous(
        levels: 5,
        bilinearReduction: true,
      );
      final b = HyperBlurAtlasPipeline.continuous(
        levels: 5,
        bilinearReduction: true,
      );
      final supported = ui.ImageFilter.isShaderFilterSupported;
      expect(b.enableCombinedFilter(), supported);
      expect(b.enableCombinedFilter(), supported);
      for (final h in [51, 80, 129]) {
        final frame = HyperBlurLiveFrame.record(
          a,
          width: 157,
          height: h,
          paint: (c) {
            c.drawColor(const ui.Color(0xff123443), ui.BlendMode.src);
            c.drawRect(
              ui.Rect.fromLTWH(5, h * .2, 117, h * .6),
              ui.Paint()..color = const ui.Color(0xffffcccc),
            );
          },
        );
        final joined = b.processImage(frame.background)!;
        final x = (await joined.image.toByteData())!,
            y = (await frame.atlas.image.toByteData())!;
        expect(x.lengthInBytes, y.lengthInBytes);
        for (int i = 0; i < x.lengthInBytes; i++) {
          expect(x.getUint8(i), closeTo(y.getUint8(i), 1));
        }
        joined.dispose();
        frame.dispose();
      }
      expect(a.enableCombinedFilter, throwsStateError);
      a.dispose();
      b.dispose();
      expect(b.enableCombinedFilter, throwsStateError);
    });
  });
}
