import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyperblur_metal/hyperblur_metal.dart';

class _PhotoBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    return ByteData.sublistView(await File('example/$key').readAsBytes());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.hyperblur/metal');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('the packaged native filter follows the tested Metal Lab sources', () {
    const pairs = {
      'shaders/HyperBlur.metal': 'HyperBlur.metal',
      'darwin/hyperblur_metal/Sources/hyperblur_metal/HyperBlur.swift':
          'HyperBlur.swift',
    };
    for (final e in pairs.entries) {
      final source = File('../../apps/metal_lab/Core/${e.value}');
      if (source.existsSync()) {
        expect(File(e.key).readAsStringSync(), source.readAsStringSync());
      }
    }
  });
  test('invalid pixels and radius are rejected before channel work', () async {
    await expectLater(
      HyperBlurMetalController.fromRgba(Uint8List(4), width: 2, height: 1),
      throwsArgumentError,
    );
    for (final strength in [11.9, 80.1, double.infinity, double.nan]) {
      await expectLater(
        HyperBlurMetalController.fromRgba(
          Uint8List(4),
          width: 1,
          height: 1,
          strength: strength,
        ),
        throwsRangeError,
      );
    }
  });
  group('channel ownership', () {
    final calls = <MethodCall>[];
    setUp(() {
      calls.clear();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'initialize':
            return 'Metal test';
          case 'create':
            return {'id': 73, 'gpuMs': 0.8};
          case 'render':
            return 0.6;
          case 'rgba':
            return Uint8List(8);
          case 'dispose':
            return null;
          default:
            throw StateError(call.method);
        }
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));
    test('pixels upload once and parameters change in-place', () async {
      final c = await HyperBlurMetalController.fromRgba(
        Uint8List(8),
        width: 2,
        height: 1,
      );
      expect(c.device, 'Metal test');
      expect(c.textureId, 73);
      expect(c.gpuMilliseconds, 0.8);
      expect(await c.render(strength: 48, offset: const Offset(-2, 1)), 0.6);
      expect(calls.last.arguments, {
        'id': 73,
        'x': -2.0,
        'y': 1.0,
        'strength': 48.0,
        'method': 'hyperBlur',
      });
      await c.render(strength: 12, method: MetalBlurMethod.mps);
      expect(calls.last.arguments['method'], 'mps');
      expect((await c.readRgba()).length, 8);
      await expectLater(
        c.render(strength: 32, offset: Offset.infinite),
        throwsArgumentError,
      );
      await c.dispose();
      await c.dispose();
      expect(calls.where((c) => c.method == 'dispose').length, 1);
      expect(calls.where((c) => c.arguments.containsKey('rgba')).length, 1);
      await expectLater(c.render(strength: 32), throwsStateError);
      await expectLater(c.readRgba(), throwsStateError);
      expect(c.view, throwsStateError);
    });
    test(
      'asset decode honors target width and passes the selected method',
      () async {
        final texture = await HyperBlurMetalController.fromAsset(
          'assets/tokyo_neon.jpg',
          targetWidth: 344,
          bundle: _PhotoBundle(),
          method: MetalBlurMethod.coreImage,
        );
        expect(texture.width, 344);
        expect(texture.height, 192);
        final args = calls.last.arguments as Map;
        expect(args['method'], 'coreImage');
        expect((args['rgba'] as Uint8List).length, 344 * 192 * 4);
        await texture.dispose();
      },
    );
    test(
      'Flutter image stays owned by caller and upload is premultiplied',
      () async {
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder)
            .drawColor(const ui.Color(0x80ff0000), ui.BlendMode.src);
        final picture = recorder.endRecording();
        final image = await picture.toImage(1, 1);
        picture.dispose();
        final texture = await HyperBlurMetalController.fromImage(image);
        expect(calls.last.arguments['rgba'], [128, 0, 0, 128]);
        await texture.dispose();
        expect(await image.toByteData(), isNotNull);
        image.dispose();
      },
    );
    testWidgets('texture view exposes the registered id', (tester) async {
      final c = await tester.runAsync(
        () => HyperBlurMetalController.fromRgba(
          Uint8List(8),
          width: 2,
          height: 1,
        ),
      );
      await tester.pumpWidget(
        SizedBox(width: 100, height: 50, child: c!.view()),
      );
      expect(tester.widget<Texture>(find.byType(Texture)).textureId, 73);
      await tester.pumpWidget(const SizedBox());
      await c.dispose();
    });
  });
  testWidgets('disabling the widget or using zero sigma preserves its child', (
    tester,
  ) async {
    for (final enabled in [false, true]) {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(devicePixelRatio: 2),
          child: HyperBlurFilter(
            sigma: enabled ? 0 : 16,
            enabled: enabled,
            child: const SizedBox.square(dimension: 20),
          ),
        ),
      );
      expect(
        tester.widget<ImageFiltered>(find.byType(ImageFiltered)).enabled,
        isFalse,
      );
    }
  });
}
