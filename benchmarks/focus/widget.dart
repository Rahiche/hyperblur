part of 'main.dart';

// Measure the actual public widget. Keep the painter and the dense pipeline
// identical across source paths. Drive paints directly, without setState
// during a trial. All four paths generate the same sequence at paint time.
class WidgetStudy extends StatefulWidget {
  const WidgetStudy({super.key});
  @override
  State<WidgetStudy> createState() => _WidgetState();
}

class _WidgetState extends State<WidgetStudy> {
  final ticks = ValueNotifier(0);
  final ids = <int>[];
  final log = <int, ui.FrameTiming>{};
  final binding = SchedulerBinding.instance;
  final output = <Object>[];
  final checks = <Object>[];
  final methods = ['cards', 'image', 'canvas', 'wide'];
  late Feed cards;
  ui.Image? owned;
  String method = '';
  int builds = 0;
  Size physical = Size.zero;

  @override
  void initState() {
    super.initState();
    binding.addTimingsCallback(report);
    binding.addPostFrameCallback((_) {
      run().catchError((Object e) async {
        await channel.invokeMethod('done', jsonEncode({'error': e.toString()}));
      });
    });
  }

  void report(List<ui.FrameTiming> batch) {
    for (final t in batch) {
      log[t.frameNumber] = t;
    }
  }

  @override
  void dispose() {
    binding.removeTimingsCallback(report);
    ticks.dispose();
    owned?.dispose();
    if (method.isNotEmpty) cards.reset();
    super.dispose();
  }

  Future<void> select(String next) async {
    cards.reset();
    ticks.value = 0;
    setState(() => method = next);
    await binding.endOfFrame;
  }

  Future<ByteData> capture(double dpr) async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: dpr);
    try {
      if (image.width != cards.w || image.height != cards.h) {
        throw StateError('Unexpected capture size');
      }
      return (await image.toByteData())!;
    } finally {
      image.dispose();
    }
  }

  Future<void> run() async {
    final hz = await channel.invokeMethod<double>('fastest');
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;
    final view = View.of(context);
    final size = view.physicalSize;
    cards = Feed(size.width.round(), size.height.round());
    for (final step in [13, 79]) {
      ByteData? reference;
      for (final m in ['canvas', 'image', 'cards', 'wide']) {
        await select(m);
        ticks.value = step;
        await binding.endOfFrame;
        final bytes = await capture(view.devicePixelRatio);
        reference ??= bytes;
        var peak = 0, total = 0, over = 0;
        for (int i = 0; i < bytes.lengthInBytes; i++) {
          if (i % 4 == 3) continue;
          final d = (bytes.getUint8(i) - reference.getUint8(i)).abs();
          total += d;
          peak = math.max(d, peak);
          if (d > 4) over++;
        }
        checks.add([step, m, peak, total, over]);
      }
    }
    final rng = math.Random(4161);
    for (int round = 0; round < 3; round++) {
      for (final m in List.of(methods)..shuffle(rng)) {
        await select(m);
        final thermal = await channel.invokeMethod<int>('thermal');
        log.clear();
        ids.clear();
        final before = builds;
        for (int step = 1; step <= 132; step++) {
          ticks.value = step;
          await binding.endOfFrame;
        }
        if (ids.length != 132 || physical != size) {
          throw StateError(
            'Incorrect draw count or atlas size: ${ids.length} $physical vs $size',
          );
        }
        final frames = ids.skip(24).toList();
        for (int n = 0; n < 80 && !frames.every(log.containsKey); n++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        final rows = frames.map((id) => log[id]!).toList();
        output.add({
          'round': round,
          'method': m,
          'thermal': thermal,
          'builds': builds - before,
          'frames': frames,
          'vsync': [
            for (final f in rows)
              f.timestampInMicroseconds(ui.FramePhase.vsyncStart),
          ],
          'ui': [for (final f in rows) f.buildDuration.inMicroseconds],
          'raster': [for (final f in rows) f.rasterDuration.inMicroseconds],
          'total': [for (final f in rows) f.totalSpan.inMicroseconds],
        });
      }
    }
    await channel.invokeMethod(
      'done',
      jsonEncode({
        'os': Platform.operatingSystem,
        'width': cards.w,
        'height': cards.h,
        'hz': hz,
        'checks': checks,
        'runs': output,
      }),
    );
  }

  ui.Image source() {
    owned?.dispose();
    if (method == 'cards') {
      cards.update(ticks.value, 18);
      return owned = cards.capture();
    }
    return owned = render(
      cards.w,
      cards.h,
      (c) => cards.update(ticks.value, 18, target: c),
    );
  }

  void glass(Canvas c, Size size, HyperBlurAtlas atlas) {
    physical = atlas.sourceSize;
    ids.add(binding.platformDispatcher.frameData.frameNumber);
    final shapes = Islands(
      8,
      ticks.value / 60,
      size,
      null,
      analytic: true,
      package: true,
    );
    liveGlass.draw(
      c,
      atlas,
      Offset.zero & size,
      shapes.drops,
      designSize: const Size(960, 540),
      bounded: method != 'wide',
    );
  }

  @override
  Widget build(BuildContext context) {
    builds++;
    if (method.isEmpty) return const SizedBox.expand();
    final child = method == 'image' || method == 'cards'
        ? HyperBlurLive.image(repaint: ticks, source: source, paintGlass: glass)
        : HyperBlurLive(
            repaint: ticks,
            paintGlass: glass,
            paintBackground: (c, size) {
              // HyperBlurLive already scales logical coordinates to physical
              // pixels. Feed.paintCard uses physical coordinates.
              c.scale(size.width / cards.w, size.height / cards.h);
              cards.update(ticks.value, 18, target: c);
            },
          );
    return RepaintBoundary(key: key, child: child);
  }
}
