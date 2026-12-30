import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyperblur/hyperblur.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.hyperblur/video');
  const path = '/video/fixture.mp4';
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  final open = <String, dynamic>{
    'id': 32,
    'width': 1920,
    'height': 1080,
    'fps': 30,
    'textureWidth': 240,
    'textureHeight': 135,
    'decoder': 'hardware',
    'hardware': true,
  };
  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'open') return open;
      if (call.method == 'next') return {'pts': 120000};
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  test(
    'Video commands contain no pixel buffers and the kernel preserves DC',
    () async {
      for (final width in [16.0, 18.9, 32.0, 48.5, 64.0, 95.5, 96.0]) {
        final player = await HyperBlurVideoController.openFile(
          path,
          sigma: width,
          mode: HyperBlurVideoMode.compact,
        );
        final args = calls.last.arguments as Map;
        expect(args['mode'], 'compact');
        expect(args['androidReduction'], 'dense');
        final taps = args['taps'] as Float32List;
        expect(taps.length, 38);
        var weight = taps[1], variance = 0.0;
        for (int i = 2; i < 38; i += 2) {
          final w = taps[i + 1], x = taps[i];
          if (w == 0) continue;
          expect(x, inInclusiveRange(i - 1, i));
          final fraction = x - (i - 1);
          variance += 2 * w * (x * x + fraction * (1 - fraction));
          weight += 2 * w;
        }
        expect(weight, closeTo(1, 1e-6));
        expect((variance * 64) / (width * width), closeTo(1, .04));
        expect(await player.nextFrame(), const Duration(milliseconds: 120));
        expect(calls.last.arguments, {'id': 32});
        await player.rewind();
        expect(player.position, isNull);
        await player.close();
        await player.close();
        await expectLater(player.nextFrame(), throwsStateError);
      }
      expect(calls.where((e) => e.method == 'close'), hasLength(7));
    },
  );
  test(
    'Prepared frames stay on one texture and only expose metadata',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'open') return {...open, 'duration': 1000000};
        if (call.method == 'next') {
          return {'pts': call.arguments['seekUs'] ?? 0, 'prepUs': 4600};
        }
        return null;
      });
      final video = await HyperBlurVideoController.openFile(
        path,
        renderAhead: true,
      );
      expect(calls.single.arguments['renderAhead'], isTrue);
      expect(video.duration, const Duration(seconds: 1));
      await video.nextFrame();
      expect(video.lastPreparation, const Duration(microseconds: 4600));
      expect(calls.last.arguments, {'id': 32});
      await video.seekFrame(const Duration(milliseconds: 500));
      expect(calls.last.arguments['seekUs'], closeTo(500000, 3));
      expect(calls.last.arguments['id'], 32);
      await video.seekFrame(const Duration(seconds: -1));
      expect(calls.last.arguments['seekUs'], 0);
      await video.close();
    },
  );

  test('Invalid inputs and software decoding are refused', () async {
    for (final sigma in [0.0, 15.0, double.nan, 97.0]) {
      await expectLater(
        HyperBlurVideoController.openFile(path, sigma: sigma),
        throwsRangeError,
      );
    }
    await expectLater(
      HyperBlurVideoController.openFile('file.mp4'),
      throwsArgumentError,
    );
    await expectLater(
      HyperBlurVideoController.openFile(path, panel: Rect.zero),
      throwsArgumentError,
    );
    expect(calls, isEmpty);
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'open' ? {...open, 'hardware': false} : null;
    });
    await expectLater(
      HyperBlurVideoController.openFile(path),
      throwsStateError,
    );
    expect(calls.last.method, 'close');
  });
  testWidgets('Widget draws the same external texture through a loop', (
    tester,
  ) async {
    int n = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'open') return open;
      if (call.method == 'next' && n++ % 2 == 0) return {'pts': 0};
      return null;
    });
    final player = await HyperBlurVideoController.openFile(path);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: HyperBlurVideo(controller: player),
      ),
    );
    final texture = tester.widget<Texture>(find.byType(Texture));
    expect(texture.textureId, 32);
    final done = player.play(loop: true);
    await tester.pump();
    expect(player.isPlaying, isTrue);
    await tester.pump(const Duration(milliseconds: 40));
    expect(calls.where((c) => c.method == 'rewind'), hasLength(1));
    expect(tester.widget<Texture>(find.byType(Texture)), same(texture));
    player.pause();
    await tester.pump(const Duration(milliseconds: 80));
    await done;
    await tester.pumpWidget(const SizedBox.shrink());
    await player.close();
  });
  test('Pausing an in-flight frame prevents another request', () async {
    final gate = Completer<Object?>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'open') return open;
      if (call.method == 'next') return gate.future;
      return null;
    });
    final p = await HyperBlurVideoController.openFile(path);
    final done = p.play(loop: true);
    p.pause();
    await expectLater(p.nextFrame(), throwsStateError);
    gate.complete({'pts': 3});
    await done;
    await p.close();
    expect(calls.map((e) => e.method), ['open', 'next', 'close']);
  });
}
