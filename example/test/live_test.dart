import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyperblur/hyperblur.dart';
import 'package:hyperblur_example/live.dart' as demo;

void main() {
  testWidgets('Live example paints, animates and pauses', (tester) async {
    await tester.runAsync(() async {
      await HyperBlurShaders.warmUp(strict: true);
      final painter = await HyperBlurDropPainter.create();
      painter?.dispose();
    });
    // Both the analytic painter and the older simple-panel fallback
    // must animate on repaint and hold the same pixels while paused.
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(key: key, child: const demo.LiveScene()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 120));
    Future<List<int>> read() async {
      final b =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await b.toImage();
      final bytes = await img.toByteData();
      img.dispose();
      return bytes!.buffer.asUint8List();
    }

    final a = (await tester.runAsync(read))!;
    await tester.pump(const Duration(milliseconds: 400));
    final b = (await tester.runAsync(read))!;
    expect(a.length, b.length);
    var changed = 0;
    for (int i = 0; i < a.length; i += 4) {
      if (a[i] != b[i]) changed++;
    }
    expect(changed, greaterThan(5000));
    await tester.tap(find.byType(demo.LiveScene));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final c = (await tester.runAsync(read))!;
    expect(c.length, b.length);
    for (int i = 0; i < c.length; i++) {
      if (c[i] != b[i]) fail('Paused image changed at byte $i');
    }
    await tester.tap(find.byType(demo.LiveScene));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
