part of '../main.dart';

const _tiles = MethodChannel('weave/tiles');
final _metalSource = rootBundle.loadString('tiles.metal');
Map<String, dynamic>? hardware;
Future<void> _upload(ui.Image img, {bool Function()? active}) async {
  final raw = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  final shader = await _metalSource;
  if (active != null && !active()) return;
  hardware = await _tiles.invokeMapMethod<String, dynamic>('start', {
    'w': img.width,
    'h': img.height,
    'shader': shader,
    'input': raw!.buffer.asUint8List(),
  });
}

Future<void> tileStudy() async {
  if (!Platform.isMacOS || sigma != 64 || width < 960) {
    throw UnsupportedError('Use macOS, sigma 64 and at least 960 pixels.');
  }
  if (action == 'tileQuality') {
    for (final name in [
      'edge',
      'orbit',
      'tide',
      'drift',
      'alpine_golden',
      'tokyo_neon',
    ]) {
      final index = ['orbit', 'tide', 'drift'].indexOf(name);
      final img = name.contains('_') ? await photo(name) : scene(index, 2.5);
      await _upload(img);
      await save('$name-stable', await render(img, 'stable'));
      for (final m in hardware!['methods'] as List) {
        final grid = (await _tiles.invokeMethod<Uint8List>('grid', {
          'method': m,
        }))!;
        await File('${out.path}/$name-$m.f16').writeAsBytes(grid);
        final pixels = (await _tiles.invokeMethod<Uint8List>('image', {
          'method': m,
        }))!;
        final buf = await ui.ImmutableBuffer.fromUint8List(pixels);
        final desc = ui.ImageDescriptor.raw(
          buf,
          width: img.width,
          height: img.height,
          pixelFormat: ui.PixelFormat.rgba8888,
        );
        final codec = await desc.instantiateCodec();
        await save('$name-$m', (await codec.getNextFrame()).image);
        codec.dispose();
        desc.dispose();
        buf.dispose();
      }
      await save(name, img);
    }
  } else if (action == 'tileMotion') {
    for (int kind = 1; kind <= 4; kind++) {
      final img = scene(-1 - kind, 0);
      await _upload(img);
      img.dispose();
      final motion = await _tiles.invokeListMethod<dynamic>('motion', {
        'vertical': kind == 3,
      });
      rows.add({'kind': kind, 'motion': motion!});
    }
  } else {
    final img = scene(motionIndex, 2.5);
    await _upload(img);
    img.dispose();
    for (int r = 0; r < repeat; r++) {
      for (final full in r.isEven ? [false, true] : [true, false]) {
        final order = [
          for (int i = 0; i < samples + 8; i++)
            [...hardware!['methods'] as List]..shuffle(random),
        ];
        const batch = 4;
        final values = await _tiles.invokeListMethod<dynamic>('measure', {
          'orders': order,
          'full': full,
          'batch': batch,
        });
        rows.add({
          'round': r,
          'full': full,
          'batch': batch,
          'warmup': 8,
          'order': order,
          'times': values!,
        });
      }
    }
  }
  await done();
}

const _techniques = {
  'manyOnTile': 'On chip',
  'inlineLinear': 'Direct pan',
  'linearGroup': 'SIMD',
  'pyramid': 'Mipmaps',
};

class MetalPreview extends StatefulWidget {
  const MetalPreview({this.source, super.key});
  final int? source;
  @override
  State<MetalPreview> createState() => _MetalPreviewState();
}

class _MetalPreviewState extends State<MetalPreview>
    with SingleTickerProviderStateMixin {
  final bool benchmark = action == 'present';
  late final Ticker ticker;
  final plan = <({String m, int pose, int round, bool keep})>[];
  int? id;
  int cursor = 0;
  bool busy = false;
  String method = _techniques.keys.first;
  String? error;
  final recent = <double>[];
  double? time;
  bool get isPattern => (widget.source ?? 0) < 0;

  @override
  void initState() {
    super.initState();
    ticker = createTicker(_tick);
    if (benchmark) {
      for (int r = 0; r < repeat; r++) {
        for (int i = -12; i < samples; i++) {
          for (final m in _techniques.keys.toList()..shuffle(random)) {
            plan.add((m: m, pose: (i + 12) * 7, round: r, keep: i >= 0));
          }
        }
      }
    }
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      final src = scene(widget.source ?? motionIndex, isPattern ? 0 : 2.5);
      try {
        await _upload(src, active: () => mounted);
      } finally {
        src.dispose();
      }
      if (!mounted) return;
      final value = await _tiles.invokeMethod<int>('open');
      if (!mounted) return;
      setState(() => id = value!);
      ticker.start();
    } catch (e) {
      _failed(e);
    }
  }

  void _failed(Object e) {
    if (benchmark) {
      debugPrintSynchronously('WEAVE_FAILED $e');
      exit(2);
    }
    if (mounted) {
      ticker.stop();
      setState(() => error = e.toString());
    }
  }

  void _tick(Duration elapsed) {
    if (busy || id == null) return;
    if (benchmark && View.of(context).physicalSize != bounds.size) {
      if (elapsed.inSeconds > 4) {
        _failed(StateError('Unexpected backing store'));
      }
      return;
    }
    busy = true;
    unawaited(_draw(elapsed));
  }

  Future<void> _draw(Duration elapsed) async {
    try {
      if (benchmark && cursor >= plan.length) {
        ticker.stop();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        hardware!['frames'] = await _tiles.invokeListMethod<int>('close');
        id = null;
        await done();
        return;
      }
      final step = benchmark ? plan[cursor] : null;
      final m = step?.m ?? method;
      final x =
          step?.pose ??
          (isPattern
              ? (elapsed.inMilliseconds ~/ 250) % 32
              : ((elapsed.inMicroseconds / 1e6) * width / 16).round());
      final timer = Stopwatch()..start();
      final us = (await _tiles.invokeMethod<double>('next', {
        'method': m,
        'x': x,
      }))!;
      timer.stop();
      if (!mounted) return;
      if (step != null) {
        if (step.keep) {
          rows.add({
            'method': m,
            'pose': x,
            'round': step.round,
            'gpu': us,
            'call': timer.elapsedMicroseconds,
            'tick': elapsed.inMicroseconds,
          });
        }
      } else if (m == method) {
        recent.add(us);
        if (recent.length >= 24) {
          recent.sort();
          setState(() => time = recent[recent.length ~/ 2] / 1000);
          recent.clear();
        }
      }
      cursor++;
    } catch (e) {
      _failed(e);
    } finally {
      busy = false;
    }
  }

  @override
  void dispose() {
    ticker.dispose();
    if (!benchmark) unawaited(_tiles.invokeMethod<void>('close'));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (error != null) {
      return Scaffold(
        appBar: AppBar(
          leading: TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Back'),
          ),
          title: const Text('Metal lab'),
        ),
        body: Center(child: Text(error!)),
      );
    }
    final dx = (width / 32).ceil() + 1, dy = (height / 32).ceil() + 1;
    return Material(
      color: const Color(0xff0d111b),
      child: LayoutBuilder(
        builder: (context, box) {
          final sx = box.maxWidth * 32 / width,
              sy = box.maxHeight * 32 / height;
          return Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              if (id != null)
                Positioned(
                  left: -.5 * sx,
                  top: -.5 * sy,
                  width: dx * sx,
                  height: dy * sy,
                  child: Texture(
                    textureId: id!,
                    filterQuality: FilterQuality.low,
                  ),
                )
              else
                const Center(child: CircularProgressIndicator()),
              if (!benchmark)
                Positioned(
                  left: 22,
                  top: 22,
                  right: 22,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xe0161822),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton(
                              onPressed: () => Navigator.of(context).pop(),
                              style: TextButton.styleFrom(
                                foregroundColor: Colors.white,
                              ),
                              child: const Text('← Back'),
                            ),
                            const SizedBox(width: 10),
                            const Text(
                              'Metal lab',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 18),
                            for (final m in _techniques.keys)
                              TextButton(
                                onPressed: () => setState(() {
                                  method = m;
                                  time = null;
                                  recent.clear();
                                }),
                                style: TextButton.styleFrom(
                                  backgroundColor: method == m
                                      ? const Color(0xffa3eee1)
                                      : Colors.transparent,
                                  foregroundColor: method == m
                                      ? Colors.black
                                      : Colors.white,
                                ),
                                child: Text(_techniques[m]!),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              if (!benchmark)
                Positioned(
                  bottom: 22,
                  left: 22,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xe0161822),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(
                        '${hardware?['device'] ?? "Metal"}   /   $width × $height   /   $dx × $dy grid   /   ${time?.toStringAsFixed(3) ?? "…"} ms GPU to grid',
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
