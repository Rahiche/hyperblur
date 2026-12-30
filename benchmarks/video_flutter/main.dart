import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:hyperblur/hyperblur.dart';

const host = MethodChannel('org.hyperblur.replay');
const channel = MethodChannel('org.hyperblur/video');
const method = String.fromEnvironment('HB_REDUCER', defaultValue: 'dense');
const probes = [0, 31, 32, 64, 96];
const cutout = Rect.fromLTRB(.08, .14, .72, .62);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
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
  final paired = <Object>[], live = <Object>[], screens = <Object>[];
  HyperBlurVideoController? player;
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
        result = {'error': '$e', 'trace': '$s'.split('\n').take(4).join('\n')};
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
    final decoders = <String>{};
    final sizes = <String, List<int>>{};
    final modes = HyperBlurVideoMode.values;
    Future<void> open(HyperBlurVideoMode mode) async {
      final previous = player;
      setState(() => player = null);
      await binding.endOfFrame;
      await previous?.close();
      final p = await HyperBlurVideoController.openFile(
        file.path,
        mode: mode,
        androidReduction: HyperBlurAndroidReduction.values.byName(method),
        panel: cutout,
        cornerRadius: 68,
      );
      if (p.size != const Size(1920, 1080))
        throw StateError('Incorrect source size');
      decoders.add(p.decoder);
      sizes[mode.name] = [
        p.textureSize.width.toInt(),
        p.textureSize.height.toInt(),
      ];
      setState(() => player = p);
      await binding.endOfFrame;
    }

    for (final mode in modes) {
      await open(mode);
      for (int r = 0; r < 3; r++) {
        if (r > 0) await player!.rewind();
        final rows = <Object>[];
        for (int i = 0; i < 128; i++) {
          final first = rng.nextBool();
          final check = r == 0 && probes.contains(i);
          final row = await channel.invokeMapMethod<Object?, Object?>('next', {
            'id': player!.textureId,
            'pair': true,
            'staged': first,
            'check': check,
          });
          if (row == null) throw StateError('Early EOF $i');
          rows.add([
            row['pts'],
            row['acquire'],
            row['direct'],
            row['copy'],
            first,
            if (check) row['quality'],
          ]);
          if (check) await inspect(mode, i);
        }
        if (await player!.nextFrame() != null)
          throw StateError('Missing end of stream');
        paired.add({
          'mode': mode.name,
          'round': r,
          'rows': rows,
          'thermal': await host.invokeMethod('thermal'),
        });
      }
    }
    for (int r = 0; r < 3; r++) {
      final cases = [
        for (final mode in [
          HyperBlurVideoMode.panel,
          HyperBlurVideoMode.compact,
        ])
          for (final staged in [false, true]) (mode, staged),
      ]..shuffle(rng);
      for (final c in cases) {
        await open(c.$1);
        await playback(r, c.$1, c.$2);
      }
    }
    final last = player;
    setState(() => player = null);
    await binding.endOfFrame;
    await last!.close();
    await file.delete();
    return {
      'os': Platform.operatingSystem,
      'display': [view.physicalSize.width, view.physicalSize.height, hz],
      'decoders': decoders.toList(),
      'sizes': sizes,
      'screens': screens,
      'paired': paired,
      'live': live,
    };
  }

  Future<void> inspect(HyperBlurVideoMode mode, int index) async {
    // This readback is outside both native timers and all live sessions.
    await Future<void>.delayed(const Duration(milliseconds: 85));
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
    screens.add([mode.name, index, cells]);
    img.dispose();
  }

  Future<void> playback(int r, HyperBlurVideoMode mode, bool staged) async {
    final watch = Stopwatch()..start();
    final starts = <int>[], ends = <int>[], pts = <int>[];
    final p = player!;
    timings.clear();
    int first = 0;
    for (int i = 0; i < 128; i++) {
      final delay = i * 1000000 ~/ 30 - watch.elapsedMicroseconds;
      if (delay > 0) await Future<void>.delayed(Duration(microseconds: delay));
      if (i == 16) first = binding.platformDispatcher.frameData.frameNumber;
      starts.add(watch.elapsedMicroseconds);
      if (staged) {
        final row = await channel.invokeMapMethod<Object?, Object?>('next', {
          'id': p.textureId,
          'staged': true,
        });
        pts.add(row!['pts'] as int);
      } else {
        pts.add((await p.nextFrame())!.inMicroseconds);
      }
      ends.add(watch.elapsedMicroseconds);
    }
    final last = binding.platformDispatcher.frameData.frameNumber;
    await Future<void>.delayed(const Duration(milliseconds: 180));
    final frames = timings
        .where((t) => t.frameNumber > first && t.frameNumber <= last)
        .toList();
    live.add({
      'round': r,
      'mode': mode.name,
      'staged': staged,
      'pts': pts,
      'start': starts,
      'end': ends,
      'thermal': await host.invokeMethod('thermal'),
      'frames': [
        for (final f in frames)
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
              child: RepaintBoundary(
                key: key,
                child: HyperBlurVideo(controller: player!, fit: BoxFit.fill),
              ),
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
