import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyperblur_video_player/hyperblur_video_player.dart';
import 'package:video_player/video_player.dart' as vp;
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class Stock extends VideoPlayerPlatform {
  final opened = <String?>[];
  bool disposed = false;
  int initialized = 0;
  @override
  Future<void> init() async {
    initialized++;
  }

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    opened.add(options.dataSource.uri);
    return 9;
  }

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.shrink();
  @override
  Future<void> dispose(int playerId) async {
    disposed = playerId == 9;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.hyperblur/video');
  final file = File('/tmp/test clip.mp4');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Stock stock;
  late HyperBlurVideoPlayers backend;
  final calls = <MethodCall>[];
  late VideoPlayerPlatform prior;
  setUp(() {
    prior = VideoPlayerPlatform.instance;
    stock = Stock();
    VideoPlayerPlatform.instance = stock;
    backend = HyperBlurVideoPlayers.install();
    calls.clear();
    int frame = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'open':
          return {
            'id': 17,
            'duration': 300000,
            'width': 1920,
            'height': 1080,
            'textureWidth': 240,
            'textureHeight': 135,
            'decoder': 'test',
            'hardware': true,
            'fps': 10,
          };
        case 'rewind':
          frame = 0;
          break;
        case 'next':
          final int? us = call.arguments['seekUs'];
          if (us != null) frame = (us / 100000).ceil();
          if (frame >= 3) return null;
          return {'pts': frame++ * 100000};
      }
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    VideoPlayerPlatform.instance = prior;
  });
  test(
    'Exact file routing preserves the other platform implementation',
    () async {
      expect(HyperBlurVideoPlayers.install(), same(backend));
      backend.enable(file);
      for (final path in ['/tmp/other.mp4', '/tmp/test clip.mp4']) {
        if (path == file.path) backend.disable(file);
        final id = await backend.create(
          DataSource(
            sourceType: DataSourceType.file,
            uri: Uri.file(path).toString(),
          ),
        );
        expect(id, 9);
        expect(backend.buildView(id!), isA<SizedBox>());
        await backend.dispose(id);
      }
      expect(stock.opened, hasLength(2));
      expect(stock.disposed, isTrue);
      expect(calls, isEmpty);
    },
  );
  test('Controller, clock and seek share one native texture', () async {
    final cycled = Completer<void>();
    final delivered = <int>[];
    backend.enable(
      file,
      HyperBlurPlayback(
        mode: HyperBlurVideoMode.compact,
        androidReadAhead: true,
        onFrame: (pts, elapsed, preparation) {
          delivered.add(pts.inMilliseconds);
          if (delivered.length >= 4 &&
              pts == Duration.zero &&
              !cycled.isCompleted) {
            cycled.complete();
          }
        },
      ),
    );
    final c = vp.VideoPlayerController.file(file);
    await c.initialize();
    expect(c.value.size, const Size(1920, 1080));
    expect(c.value.duration.inMilliseconds, 300);
    expect(calls.first.arguments['readAhead'], true);
    expect(calls.first.arguments['path'], file.path);
    final view = backend.buildView(c.playerId);
    expect((view as Texture).textureId, 17);
    await c.seekTo(const Duration(milliseconds: 100));
    expect((await c.position)?.inMilliseconds, 100);
    await c.setLooping(true);
    await c.play();
    await cycled.future.timeout(const Duration(seconds: 3));
    await c.pause();
    expect(delivered, containsAllInOrder([0, 100, 200, 0]));
    final paused = delivered.length;
    await Future<void>.delayed(const Duration(milliseconds: 145));
    expect(delivered, hasLength(paused));
    await c.dispose();
    expect(stock.opened, isEmpty);
    for (final method in ['open', 'close']) {
      expect(calls.where((c) => c.method == method), hasLength(1));
    }
  });
  test(
    'Unsupported source fails initialization without hanging disposal',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(
          code: 'unsupported',
          message: 'Unsupported file',
        );
      });
      final c = backend.file(file);
      await expectLater(c.initialize(), throwsA(isA<PlatformException>()));
      expect(c.value.hasError, true);
      await c.dispose().timeout(const Duration(seconds: 2));
    },
  );
}
