import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyperblur/hyperblur.dart';

void main() {
  testWidgets('One full-size recording per repaint, no widget rebuild', (
    tester,
  ) async {
    await tester.runAsync(() => HyperBlurShaders.warmUp(strict: true));
    final ticks = ValueNotifier(0);
    int builds = 0, recordings = 0, glass = 0;
    late ui.Size physical;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(devicePixelRatio: 2),
        child: Center(
          child: SizedBox(
            width: 141.25,
            height: 92.5,
            child: Builder(
              builder: (context) {
                builds++;
                return HyperBlurLive(
                  repaint: ticks,
                  paintBackground: (c, size) {
                    recordings++;
                    c.drawColor(
                      ticks.value.isEven
                          ? const Color(0xff7744ff)
                          : const Color(0xff443366),
                      BlendMode.src,
                    );
                  },
                  paintGlass: (c, size, atlas) {
                    glass++;
                    physical = atlas.sourceSize;
                    atlas.drawLevel(c, 1, Offset.zero & size);
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(physical, const Size(283, 185));
    final earlier = recordings, previous = glass;
    for (int i = 0; i < 3; i++) {
      ticks.value++;
      await tester.pump();
    }
    expect(recordings - earlier, 3);
    expect(glass - previous, 3);
    expect(builds, 1);
    await tester.pumpWidget(const SizedBox());
    ticks.value++;
    await tester.pump();
    expect(recordings - earlier, 3);
    ticks.dispose();
  });

  testWidgets('Image source and user pipeline stay caller-owned', (
    tester,
  ) async {
    await tester.runAsync(() => HyperBlurShaders.warmUp(strict: true));
    final bank = HyperBlurAtlasPipeline([48, 64, 80], dense: true);
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xff555555), ui.BlendMode.src);
    final pic = recorder.endRecording();
    final image = pic.toImageSync(305, 117);
    pic.dispose();
    int rendered = 0;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(devicePixelRatio: 2),
        child: HyperBlurLive.image(
          source: () => image,
          pipeline: bank,
          paintGlass: (canvas, size, atlas) {
            expect(atlas.sourceSize, const Size(305, 117));
            expect(atlas.sigmas, [48, 64, 80]);
            rendered++;
            atlas.drawLevel(canvas, 0, Offset.zero & size);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(rendered, greaterThan(0));
    await tester.pumpWidget(const SizedBox());
    final result = bank.processImage(image);
    expect(result, isNotNull);
    result!.dispose();
    image.dispose();
    bank.dispose();
  });
}
