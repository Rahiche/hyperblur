import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:hyperblur_video_player/hyperblur_video_player.dart';
import 'package:video_player/video_player.dart';

const host = MethodChannel('org.hyperblur.replay');
late final HyperBlurVideoPlayers backend;
const cutout = Rect.fromLTRB(.08, .14, .72, .62);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  backend = HyperBlurVideoPlayers.install();
  runApp(
    const Directionality(textDirection: TextDirection.ltr, child: Study()),
  );
}

class Study extends StatefulWidget {
  const Study({super.key});
  @override
  State<Study> createState() => _StudyState();
}

class _StudyState extends State<Study> with SingleTickerProviderStateMixin {
  final binding = SchedulerBinding.instance;
  final timings = <ui.FrameTiming>[];
  final key = GlobalKey();
  final rng = math.Random(401601);
  final live = <Object>[], screens = <Object>[];
  VideoPlayerController? player;
  late final AnimationController clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
  )..repeat();

  @override
  void initState() {
    super.initState();
    binding.addTimingsCallback(timings.addAll);
    binding.addPostFrameCallback((_) async {
      Object result;
      try {
        result = await run();
      } catch (e, s) {
        result = {'error': '$e', 'trace': '$s'.split('\n').take(8).join('\n')};
      }
      clock.stop();
      await host.invokeMethod('done', jsonEncode(result));
    });
  }

  Future<Object> run() async {
    final hz = await host.invokeMethod<double>('fastest');
    final bytes = await rootBundle.load('reel.mp4');
    final file = File('${Directory.systemTemp.path}/hyperblur-reel.mp4');
    await file.writeAsBytes(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    );
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (!mounted) throw StateError('Closed');
    final view = View.of(context);
    final lengths = <String, int>{};
    final samples = <List<int>>[];
    final watch = Stopwatch()..start();
    Future<void> detach() async {
      final previous = player;
      setState(() => player = null);
      await binding.endOfFrame;
      await previous?.dispose().timeout(const Duration(seconds: 10));
    }

    Future<void> open(String route) async {
      await detach();
      samples.clear();
      if (route == 'stock') {
        backend.disable(file);
      } else {
        backend.enable(
          file,
          HyperBlurPlayback(
            mode: route.startsWith('compact')
                ? HyperBlurVideoMode.compact
                : HyperBlurVideoMode.panel,
            panel: cutout,
            cornerRadius: 68,
            androidReadAhead: route.endsWith('Ahead'),
            renderAhead: route.endsWith('Ready'),
            onFrame: (pts, elapsed, preparation) => samples.add([
              pts.inMicroseconds,
              elapsed.inMicroseconds,
              watch.elapsedMicroseconds,
              preparation.inMicroseconds,
              binding.platformDispatcher.frameData.frameNumber,
            ]),
          ),
        );
      }
      final c = VideoPlayerController.file(file);
      await c.initialize().timeout(const Duration(seconds: 20));
      if (c.value.size != const Size(1920, 1080) ||
          (c.value.duration.inMilliseconds - 4233).abs() > 3 &&
              (c.value.duration.inMilliseconds - 4267).abs() > 3) {
        throw StateError(
          'Bad video metadata $route ${c.value.size.width} ${c.value.size.height} ${c.value.duration}',
        );
      }
      lengths[route] = c.value.duration.inMicroseconds;
      setState(() => player = c);
      await binding.endOfFrame;
    }

    final routes = [
      'panel',
      'compact',
      'panelReady',
      'compactReady',
      if (Platform.isAndroid) ...['panelAhead', 'compactAhead'],
    ];
    for (final route in [...routes, 'stock']) {
      await open(route);
      final c = player!;
      await inspect(route, 0);
      await c.play();
      await Future<void>.delayed(const Duration(milliseconds: 325));
      await c.pause();
      final p1 = await c.position;
      await Future<void>.delayed(const Duration(milliseconds: 110));
      final p2 = await c.position;
      if (p1 == null || p2 == null || (p2 - p1).inMilliseconds.abs() > 45)
        throw StateError('pause $route $p1 $p2');
      await c.seekTo(Duration(milliseconds: route == 'stock' ? 2150 : 2133));
      await inspect(route, 64);
      await c.seekTo(Duration(milliseconds: route == 'stock' ? 1050 : 1033));
      await inspect(route, 31);
      if (route == 'stock') {
        if (samples.isNotEmpty) throw StateError('Unexpected stock override');
      } else {
        await c.setLooping(true);
        await c.setPlaybackSpeed(1.5);
        await c.seekTo(const Duration(milliseconds: 4133));
        samples.clear();
        await c.play();
        await Future<void>.delayed(const Duration(milliseconds: 650));
        await c.pause();
        if (!samples.any((r) => r[0] == 0) || samples.last.first == 0)
          throw StateError('loop $route ${samples.length}');
      }
    }
    for (int round = 0; round < 4; round++) {
      routes.shuffle(rng);
      for (final route in routes) {
        await open(route);
        final c = player!;
        timings.clear();
        await c.play();
        for (int n = 0; n < 1500 && !c.value.isCompleted; n++) {
          if (c.value.hasError) throw StateError(c.value.errorDescription!);
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        if (!c.value.isCompleted)
          throw StateError('incomplete $route ${samples.length}');
        if (samples.length != 128)
          throw StateError('Unexpected deliveries $route ${samples.length}');
        await Future<void>.delayed(const Duration(milliseconds: 250));
        live.add({
          'route': route,
          'round': round,
          'steps': samples.toList(),
          'thermal': await host.invokeMethod('thermal'),
          'frames': [
            for (final f in timings)
              if (f.frameNumber > samples[16][4] &&
                  f.frameNumber <= samples.last[4])
                [
                  f.frameNumber,
                  f.timestampInMicroseconds(ui.FramePhase.vsyncStart),
                  f.buildDuration.inMicroseconds,
                  f.rasterDuration.inMicroseconds,
                  f.totalSpan.inMicroseconds,
                ],
          ],
        });
      }
    }
    await detach();
    await file.delete();
    return {
      'os': Platform.operatingSystem,
      'display': [view.physicalSize.width, view.physicalSize.height, hz],
      'screens': screens,
      'lengths': lengths,
      'live': live,
    };
  }

  Future<void> inspect(String mode, int index) async {
    // This readback is outside both native timers and all live sessions.
    await Future<void>.delayed(const Duration(milliseconds: 230));
    await binding.endOfFrame;
    final obj =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await obj.toImage(pixelRatio: 160 / obj.size.width);
    final data = (await img.toByteData())!;
    final cells = <int>[];
    for (int y = 0; y < 4; y++)
      for (int x = 0; x < 6; x++) {
        final sums = [0, 0, 0];
        var n = 0;
        for (int j = img.height * y ~/ 4; j < img.height * (y + 1) ~/ 4; j++) {
          for (int i = img.width * x ~/ 6; i < img.width * (x + 1) ~/ 6; i++) {
            for (int k = 0; k < 3; k++) {
              sums[k] += data.getUint8(4 * (j * img.width + i) + k);
            }
            n++;
          }
        }
        cells.addAll(sums.map((s) => (s / n).round()));
      }
    screens.add([mode, index, cells]);
    img.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: Stack(
      fit: StackFit.expand,
      children: [
        if (player != null)
          Center(
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: RepaintBoundary(key: key, child: VideoPlayer(player!)),
            ),
          ),
        AnimatedBuilder(
          animation: clock,
          builder: (context, child) => Align(
            alignment: Alignment(
              .87 * math.sin(clock.value * 2 * math.pi),
              .88,
            ),
            child: child,
          ),
          child: const SizedBox(
            width: 48,
            height: 8,
            child: ColoredBox(color: Colors.white),
          ),
        ),
      ],
    ),
  );
}
