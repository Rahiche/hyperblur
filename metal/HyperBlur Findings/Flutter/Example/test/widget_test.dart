import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wide_example/main.dart' show makeArt, Studio, StudyPainter;

Future<ui.Image> render(
  WideImageBlur blur,
  ui.Image image, {
  bool clip = false,
}) async {
  final recorder = ui.PictureRecorder();
  final c = Canvas(recorder);
  if (clip) c.clipRect(const Rect.fromLTWH(64, 0, 193, 143));
  final count = c.getSaveCount();
  blur.draw(c, image, destination: const Rect.fromLTWH(0, 0, 257, 143));
  expect(c.getSaveCount(), count);
  final p = recorder.endRecording();
  final result = await p.toImage(257, 143);
  p.dispose();
  return result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('rejects strengths outside calibrated interval', () async {
    for (final v in [47.0, 65.0, double.nan, double.infinity]) {
      await expectLater(WideImageBlur.load(sigma: v), throwsRangeError);
    }
  });
  test(
    'framework assets work without package or shader declarations',
    () async {
      final src = makeArt();
      final blur = await WideImageBlur.load();
      final image = await render(blur, src, clip: true);
      final bytes = (await image.toByteData())!;
      expect(bytes.getUint8(3), 0);
      expect(bytes.getUint8(4 * (72 * 257 + 144) + 3), 255);
      expect(
        bytes.getUint32(4 * (5 * 257 + 117)),
        isNot(bytes.getUint32(4 * (130 * 257 + 117))),
      );
      image.dispose();
      blur.dispose();
      blur.dispose();
      expect(
        () => blur.draw(Canvas(ui.PictureRecorder()), src),
        throwsStateError,
      );
      src.dispose();
    },
  );
  test('an odd solid image stays constant through the clamped edges', () async {
    final rec = ui.PictureRecorder();
    Canvas(rec).drawColor(const Color(0xff4182bc), BlendMode.src);
    final pic = rec.endRecording();
    final src = await pic.toImage(257, 143);
    pic.dispose();
    final blur = await WideImageBlur.load(sigma: 48, useMipmaps: false);
    final image = await render(blur, src);
    final bytes = (await image.toByteData())!;
    for (final p in [0, 256, 257 * 142, 257 * 143 - 1, 257 * 71 + 128]) {
      for (int k = 0; k < 4; k++) {
        expect(bytes.getUint8(4 * p + k), closeTo([65, 130, 188, 255][k], 1));
      }
    }
    blur.dispose();
    src.dispose();
    image.dispose();
  });

  testWidgets('moving the divider and changing filters keeps the same source', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: Studio()));
    final target = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is StudyPainter,
    );
    for (int i = 0; i < 80 && target.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    StudyPainter current() =>
        tester.widget<CustomPaint>(target).painter! as StudyPainter;
    final original = current();
    final box = tester.getRect(target);
    final p = await tester.startGesture(
      Offset(box.left + box.width * .33, box.center.dy),
    );
    await p.moveTo(Offset(box.left + box.width * .74, box.center.dy));
    await p.up();
    await tester.pump();
    expect(current().split, closeTo(.74, .001));
    await tester.tap(find.text('Flutter'));
    await tester.pumpAndSettle();
    expect(current().source, same(original.source));
    expect(current().mode, 1);
    await tester.tap(find.text('HyperBlur'));
    await tester.pumpAndSettle();
    expect(current().mode, 0);
  });
}
