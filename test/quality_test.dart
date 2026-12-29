import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyperblur/hyperblur.dart';

void main() {
  testWidgets(
    'All image tiers preserve mean brightness across all 32 stripe offsets',
    (tester) async {
      await tester.runAsync(() async {
        await HyperBlurShaders.warmUp(strict: true);
        final pipe = HyperBlurPipeline();
        expect(HyperBlurShaders.downsampleProgram, isNotNull);
        for (var phase = 0; phase < 32; phase++) {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          canvas.drawColor(Colors.black, BlendMode.src);
          final white = Paint()..color = Colors.white;
          for (var i = phase; i < 64; i += 32) {
            canvas.drawRect(Rect.fromLTWH(i.toDouble(), 0, 1, 64), white);
          }
          final picture = recorder.endRecording();
          final input = await picture.toImage(64, 64);
          picture.dispose();
          for (final tier in HyperBlurTier.values) {
            final field = pipe.processImage(
              input,
              sigma: 64,
              tier: tier,
              linearLight: false,
            )!;
            final data = (await field.image.toByteData())!;
            final red = [
              for (int i = 0; i < data.lengthInBytes; i += 4) data.getUint8(i),
            ];
            expect(
              red,
              everyElement(closeTo(255 / 32, 2)),
              reason: '$tier at offset $phase',
            );
            field.dispose();
          }
          input.dispose();
        }
        pipe.dispose();
      });
    },
  );
  testWidgets('Controller capture and static background replacement', (
    tester,
  ) async {
    await tester.runAsync(HyperBlurShaders.warmUp);
    expect(HyperBlurShaders.reconstructProgram, isNotNull);
    final ctrl = HyperBlurScopeController();
    addTearDown(ctrl.dispose);
    final key = GlobalKey();
    tester.view.physicalSize = const Size(200, 160);
    addTearDown(tester.view.resetPhysicalSize);
    Widget scene(Color color) => MaterialApp(
      home: HyperBlurScope(
        sigma: 32,
        controller: ctrl,
        background: ColoredBox(color: color, child: const SizedBox.expand()),
        overlay: RepaintBoundary(
          key: key,
          child: const HyperBlurCard(
            padding: EdgeInsets.zero,
            borderWidth: 0,
            specularStrength: 0,
            saturationBoost: 0,
            tintStrength: 0,
            child: SizedBox.expand(),
          ),
        ),
      ),
    );
    Future<void> read(List<int> expected) async {
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage();
        final data = (await image.toByteData())!;
        final index =
            (image.width * (image.height ~/ 2) + (image.width ~/ 2)) * 4;
        expect([
          for (int i = 0; i < 4; i++) data.getUint8(index + i),
        ], expected);
        image.dispose();
      });
    }

    await tester.pumpWidget(scene(const Color(0xffff0000)));
    await tester.pumpAndSettle();
    await read([255, 0, 0, 255]);
    await tester.pumpWidget(scene(const Color(0xff0000ff)));
    await tester.pumpAndSettle();
    await read([0, 0, 255, 255]);
    await tester.pumpWidget(scene(const Color(0xff00ff00)));
    await tester.pumpAndSettle();
    await read([0, 255, 0, 255]);
    await tester.pumpWidget(scene(const Color(0xffff00ff)));
    await tester.pumpAndSettle();
    await read([255, 0, 255, 255]);
    ctrl.markNeedsCapture();
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pumpAndSettle();
    await read([255, 0, 255, 255]);
  });
  testWidgets('Toggle updateEveryFrame on, off, on', (tester) async {
    for (final live in [true, false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          home: HyperBlurScope(
            updateEveryFrame: live,
            background: const SizedBox.expand(),
            overlay: const SizedBox.expand(),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    }
  });
  test('Scale boundaries, capture costs and signed velocities', () {
    for (final boundary in [3.5, 8.5, 17.0, 34.0, 68.0, 136.0, 272.0, 512.0]) {
      for (final sigma in [boundary - 0.001, boundary, boundary + 0.001]) {
        final grid = HyperBlurMath.coarseGrid(const Size(1919, 1079), sigma);
        expect(HyperBlurMath.residualSigma(sigma), lessThanOrEqualTo(3.5));
        expect(grid.width * grid.scale * grid.uvScaleX, closeTo(1919, 1e-6));
        for (final tier in HyperBlurTier.values) {
          final step = HyperBlurMath.captureScale(tier, grid.scale);
          expect(grid.scale % step, 0);
        }
      }
    }
    expect(HyperBlurTier.values.map((t) => HyperBlurMath.captureScale(t, 32)), [
      32,
      8,
      8,
      1,
    ]);
    expect(
      HyperBlurMath.recommendTier(sigma: 64, velocityPxPerFrame: -1.5),
      HyperBlurTier.temporal,
    );
  });

  testWidgets('Odd sizes, alpha and history reset on color and mode changes', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await HyperBlurShaders.warmUp(strict: true);
      final pipe = HyperBlurPipeline();
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawColor(const Color(0x8060a0f0), BlendMode.src);
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 45, 67),
        Paint()..color = const Color(0x40220011),
      );
      final picture = recorder.endRecording();
      final input = await picture.toImage(99, 67);
      picture.dispose();
      Future<List<int>> render(
        HyperBlurTier tier,
        bool linear,
        double sigma,
      ) async {
        final field = pipe.processImage(
          input,
          sigma: sigma,
          tier: tier,
          shiftPixels: const Offset(0.75, -0.5),
          linearLight: linear,
        )!;
        final bytes = (await field.image.toByteData())!.buffer.asUint8List();
        expect(bytes.length, field.grid.memoryBytes);
        for (var i = 0; i < bytes.length; i += 4) {
          expect(
            bytes.sublist(i, i + 3),
            everyElement(lessThanOrEqualTo(bytes[i + 3])),
          );
        }
        field.dispose();
        return bytes;
      }

      await render(HyperBlurTier.temporal, true, 16);
      final first = await render(HyperBlurTier.temporal, false, 16);
      await render(HyperBlurTier.temporal, false, 16);
      await render(HyperBlurTier.balanced, false, 16);
      expect(await render(HyperBlurTier.temporal, false, 16), first);
      pipe.resetHistory();
      expect(await render(HyperBlurTier.temporal, false, 16), first);
      await render(HyperBlurTier.exact, false, 512);
      input.dispose();
      pipe.dispose();
    });
  });
  test('Phase projection preserves variance and cancels the 4-cycle', () {
    for (var k = 1600; k <= 2050; k++) {
      final sigma = k / 1000;
      final w = HyperBlurMath.residualWeights(sigma, matchPhases: true);
      expect(w, everyElement(isNonNegative));
      double variance = 0;
      final mass = List.filled(4, 0.0);
      for (var i = 1 - w.length; i < w.length; i++) {
        mass[i % 4] += w[i.abs()];
        variance += i * i * w[i.abs()];
      }
      expect(mass, everyElement(closeTo(0.25, 1e-12)));
      expect(variance, closeTo(sigma * sigma, 1e-12));
    }
    expect(
      HyperBlurMath.residualWeights(1, matchPhases: true),
      HyperBlurMath.residualWeights(1),
    );
  });

  testWidgets('Repeated phase mask is flat after matched filtering', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await HyperBlurShaders.warmUp(strict: true);
      final pipe = HyperBlurPipeline();
      final tile = ui.PictureRecorder();
      final canvas = Canvas(tile);
      final paint = Paint()..color = Colors.white;
      for (int y = 0; y < 16; y++) {
        int column = 0, parity = 0;
        for (int b = 0; b < 4; b++) {
          final bit = (y >> b) & 1;
          parity ^= bit;
          column |= bit << (3 - b);
        }
        column ^= 15 * parity;
        canvas.drawRect(
          Rect.fromLTWH((column & 12) * 2.0, y * 2.0, 8, 2),
          paint,
        );
      }
      final pic = tile.endRecording();
      final scene = ui.PictureRecorder();
      final c = Canvas(scene)..drawColor(Colors.black, BlendMode.src);
      for (int y = 0; y < 20; y++) {
        for (int x = 0; x < 20; x++) {
          c.save();
          c.translate(32.0 * x, 32.0 * y);
          c.drawPicture(pic);
          c.restore();
        }
      }
      final image = scene.endRecording();
      final input = await image.toImage(640, 640);
      for (final tier in HyperBlurTier.values) {
        final field = pipe.processImage(
          input,
          sigma: 64,
          linearLight: false,
          preserveEdges: true,
          tier: tier,
        )!;
        expect(field.guard, 2);
        final view = HyperBlurImage.fromField(field);
        expect(view.uvOrigin, const Offset(2 / 24, 2 / 24));
        expect(view.uvScale, const Offset(20 / 24, 20 / 24));
        expect((field.image.width, field.image.height), (24, 24));
        final bytes = (await field.image.toByteData())!;
        if (tier != HyperBlurTier.fast) {
          for (int y = 8; y < 16; y++) {
            for (int x = 8; x < 16; x++) {
              expect(
                bytes.getUint8(4 * (24 * y + x)),
                closeTo(255 / 4, 2),
                reason: '$tier at $x,$y',
              );
            }
          }
        }
        field.dispose();
      }
      input.dispose();
      image.dispose();
      pic.dispose();
      pipe.dispose();
    });
  });

  testWidgets('Batched scope clips the union and registers the guarded field', (
    tester,
  ) async {
    await tester.runAsync(HyperBlurShaders.warmUp);
    final key = GlobalKey();
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final dpr in [1.0, 1.5, 2.0, 3.0]) {
      tester.view.devicePixelRatio = dpr;
      tester.view.physicalSize = Size(603, 231) * dpr;
      await tester.pumpWidget(
        MaterialApp(
          home: HyperBlurScope(
            sigma: 64 / dpr,
            sampleFullImage: true,
            background: const Row(
              children: [
                Expanded(
                  child: ColoredBox(
                    color: Colors.red,
                    child: SizedBox.expand(),
                  ),
                ),
                Expanded(
                  child: ColoredBox(
                    color: Colors.blue,
                    child: SizedBox.expand(),
                  ),
                ),
              ],
            ),
            overlay: RepaintBoundary(
              key: key,
              child: HyperBlurPanelGroup(
                regions: [
                  RRect.fromRectAndRadius(
                    const Rect.fromLTWH(5, 5, 380, 130),
                    Radius.zero,
                  ),
                  RRect.fromRectAndRadius(
                    const Rect.fromLTWH(250, 5, 345, 130),
                    Radius.zero,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final render =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await render.toImage();
        final b = (await image.toByteData())!;
        int channel(int x, int y, int i) =>
            b.getUint8((image.width * y + x) * 4 + i);
        expect(channel(28, 20, 0), greaterThan(210));
        expect(channel(570, 20, 2), greaterThan(210));
        expect(channel(300, 20, 3), 255);
        expect(channel(300, 160, 3), 0);
        image.dispose();
      });
    }
  });

  testWidgets(
    'Fractional reprojection tracks a moving ramp and rejects a scene cut',
    (tester) async {
      await tester.runAsync(() async {
        await HyperBlurShaders.warmUp(strict: true);
        final pipe = HyperBlurPipeline();
        Future<ui.Image> ramp(int shift) async {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          for (int x = 0; x < 1024; x++) {
            final red = ((x + shift) ~/ 4).clamp(0, 255);
            canvas.drawRect(
              Rect.fromLTWH(x.toDouble(), 0, 1, 128),
              Paint()..color = Color.fromARGB(255, red, 0, 0),
            );
          }
          final p = recorder.endRecording();
          final frame = await p.toImage(1024, 128);
          p.dispose();
          return frame;
        }

        Future<List<int>> capture(ui.Image frame, double delta) async {
          final result = pipe.processImage(
            frame,
            sigma: 64,
            tier: HyperBlurTier.temporal,
            shiftPixels: Offset(delta, 0),
            linearLight: false,
          )!;
          final bytes = (await result.image.toByteData())!;
          result.dispose();
          return [for (int x = 8; x < 24; x++) bytes.getUint8((32 + x) * 4)];
        }

        final previous = await ramp(0);
        for (final shift in [-16, 16]) {
          final current = await ramp(shift);
          pipe.resetHistory();
          final expected = await capture(current, 0);
          pipe.resetHistory();
          await capture(previous, 0);
          final aligned = await capture(current, shift.toDouble());
          pipe.resetHistory();
          await capture(previous, 0);
          final unaligned = await capture(current, 0);
          for (int i = 0; i < expected.length; i++) {
            expect(aligned[i], closeTo(expected[i], 1));
            expect((unaligned[i] - expected[i]).abs(), greaterThan(1));
          }
          current.dispose();
        }
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(const Color(0xff00ff00), BlendMode.src);
        final cut = recorder.endRecording();
        final green = await cut.toImage(1024, 128);
        expect(await capture(green, 0), everyElement(0));
        cut.dispose();
        green.dispose();
        previous.dispose();
        pipe.dispose();
      });
    },
  );
}
