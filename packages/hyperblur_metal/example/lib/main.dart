import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:hyperblur_metal/hyperblur_metal.dart';
import 'package:image_picker/image_picker.dart';

import 'score.dart';
import 'study.dart';
import 'wipe.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final seed = Platform.environment['HB_FLUTTER_BENCH'];
  if (seed != null && Platform.isMacOS) {
    try {
      if (seed == 'preview') {
        await exportPreview();
      } else {
        await runStudy(int.parse(seed));
      }
      await stdout.flush();
      exit(0);
    } catch (e, s) {
      stderr.writeln('$e\n$s');
      exit(1);
    }
  }
  runApp(
    MaterialApp(
      title: 'HyperBlur Flutter',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: ink,
        colorScheme: ColorScheme.fromSeed(
          seedColor: mint,
          brightness: Brightness.dark,
        ).copyWith(primary: mint, secondary: purple, surface: panel),
        dividerColor: stroke,
        sliderTheme: const SliderThemeData(
          activeTrackColor: mint,
          thumbColor: Colors.white,
          inactiveTrackColor: stroke,
          trackHeight: 5,
        ),
      ),
      home: const Lab(),
    ),
  );
}

class Lab extends StatefulWidget {
  const Lab({super.key});
  @override
  State<Lab> createState() => _LabState();
}

class _LabState extends State<Lab> with SingleTickerProviderStateMixin {
  int width = 1920, method = 0;
  String asset = tokyo;
  Uint8List? file;
  double strength = 32, split = .45;
  Offset offset = Offset.zero;
  HyperBlurMetalController? metal;
  ui.Image? image;
  List<Sample> values = [];
  bool loading = true, measuring = false, playing = false;
  String? error;
  late final Ticker ticker;
  bool get locked => loading || measuring;
  Future<void>? currentFrame;
  bool dirty = false;

  @override
  void initState() {
    super.initState();
    ticker = createTicker(_tick);
    _load(first: true);
  }

  void _tick(Duration d) {
    if (locked || currentFrame != null || !playing) return;
    final t = d.inMicroseconds * 1e-6;
    setState(
      () => offset = Offset(
        width * .033 * math.sin(t),
        width * .009 * math.sin(1.75 * t),
      ),
    );
    _request();
  }

  void _request() {
    if (locked || metal == null || method == 3) return;
    dirty = true;
    currentFrame ??= _render().whenComplete(() => currentFrame = null);
  }

  Future<void> _render() async {
    try {
      while (mounted && dirty && !locked && method != 3) {
        dirty = false;
        await metal!.render(
          strength: strength,
          offset: offset,
          method: MetalBlurMethod.values[method],
        );
      }
    } catch (e) {
      _fail(e);
    }
  }

  void _fail(Object e) {
    if (!mounted) return;
    ticker.stop();
    setState(() {
      error = e.toString();
      playing = false;
    });
  }

  Future<void> _load({bool first = false}) async {
    setState(() {
      error = null;
      loading = true;
      values = [];
      offset = Offset.zero;
    });
    ui.Image? next;
    HyperBlurMetalController? controller;
    try {
      await currentFrame;
      next = await photo(width, asset, bytes: file);
      controller = await HyperBlurMetalController.fromImage(
        next,
        strength: strength,
        method: MetalBlurMethod.values[method == 3 ? 0 : method],
      );
      if (!mounted) return;
      final old = metal, oldImage = image;
      setState(() {
        image = next;
        metal = controller;
        next = null;
        controller = null;
        loading = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        oldImage?.dispose();
        unawaited(old?.dispose());
      });
      if (first) await _measure();
    } catch (e) {
      _fail(e);
      if (mounted) {
        setState(() {
          loading = false;
          image?.dispose();
          image = null;
          unawaited(metal?.dispose());
          metal = null;
        });
      }
    } finally {
      next?.dispose();
      await controller?.dispose();
    }
  }

  Future<void> _open() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        requestFullMetadata: false,
      );
      if (picked == null || !mounted) return;
      final bytes = await picked.readAsBytes();
      if (!mounted || locked) return;
      file = bytes;
      await _load();
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _measure() async {
    if (locked || metal == null) return;
    setState(() {
      error = null;
      measuring = true;
      values = [];
    });
    try {
      await currentFrame;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final samples = await measure(metal!, strength);
      if (!mounted) return;
      await metal!.render(
        strength: strength,
        method: MetalBlurMethod.values[method == 3 ? 0 : method],
        offset: offset,
      );
      if (mounted) setState(() => values = samples);
    } catch (e) {
      _fail(e);
    } finally {
      if (mounted) setState(() => measuring = false);
    }
  }

  @override
  void dispose() {
    ticker.dispose();
    image?.dispose();
    unawaited(metal?.dispose());
    super.dispose();
  }

  Widget _choice(String text, bool selected, VoidCallback callback) {
    return TextButton(
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        minimumSize: const Size(42, 36),
        padding: const EdgeInsets.symmetric(horizontal: 13),
        foregroundColor: selected ? mint : muted,
        backgroundColor: selected ? const Color(0xff17342f) : panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: selected ? const Color(0xff34665d) : stroke),
        ),
      ),
      onPressed: locked ? null : callback,
      child: Text(text),
    );
  }

  Widget _controls() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          const Text(
            'Blur strength',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const Spacer(),
          Text(
            '${strength.round()} px',
            style: numberStyle.copyWith(
              fontWeight: FontWeight.w600,
              fontSize: 17,
              color: mint,
            ),
          ),
        ],
      ),
      Slider(
        value: strength,
        min: 12,
        max: 80,
        divisions: 68,
        padding: const EdgeInsets.symmetric(vertical: 14),
        onChanged: locked
            ? null
            : (s) {
                setState(() {
                  strength = s;
                  values = [];
                });
                _request();
              },
      ),
      Wrap(
        spacing: 6,
        children: [
          for (final v in [16, 32, 48, 64, 80])
            _choice('$v', strength == v, () {
              setState(() {
                strength = v.toDouble();
                values = [];
              });
              _request();
            }),
        ],
      ),
      const SizedBox(height: 20),
      Score(
        data: values,
        busy: measuring,
        start: locked || metal == null ? null : _measure,
      ),
    ],
  );

  Widget _preview() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        spacing: 7,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final s in [tokyo, alpine])
            _choice(
              s == tokyo ? 'Tokyo' : 'Alpine',
              file == null && asset == s,
              () {
                asset = s;
                file = null;
                _load();
              },
            ),
          TextButton.icon(
            onPressed: locked ? null : _open,
            icon: const Icon(Icons.add_photo_alternate_outlined, size: 19),
            label: Text(file == null ? 'Open image' : 'Replace image'),
          ),
        ],
      ),
      const SizedBox(height: 12),
      if (loading || image == null)
        AspectRatio(
          aspectRatio: 16 / 9,
          child: ColoredBox(
            color: panel,
            child: Center(
              child: loading
                  ? const CircularProgressIndicator()
                  : TextButton(onPressed: _load, child: const Text('Reload')),
            ),
          ),
        )
      else if (measuring)
        AspectRatio(
          aspectRatio: 16 / 9,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(17),
            child: Stack(
              fit: StackFit.expand,
              children: [
                RawImage(image: image, fit: BoxFit.fill),
                const ColoredBox(
                  color: Color(0x76000000),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ],
            ),
          ),
        )
      else
        Wipe(
          image: image!,
          controller: metal!,
          method: method,
          strength: strength,
          offset: offset,
          split: split,
          onChanged: (s) => setState(() => split = s),
          scene: file != null
              ? 'Flutter'
              : asset == tokyo
              ? 'Tokyo'
              : 'Alpine',
        ),
      if (error != null)
        Text(error!, style: const TextStyle(color: Colors.orangeAccent)),
      const SizedBox(height: 8),
      Wrap(
        spacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          TextButton.icon(
            onPressed: locked || metal == null
                ? null
                : () {
                    setState(() => playing = !playing);
                    if (playing) {
                      ticker.start();
                    } else {
                      ticker.stop();
                    }
                  },
            icon: Icon(
              playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            ),
            label: Text(playing ? 'Pause' : 'Motion'),
          ),
          const Text(
            'Drag to compare',
            style: TextStyle(color: muted, fontSize: 13),
          ),
          for (final w in [1920, 3840])
            _choice(w == 1920 ? '1080p' : '4K', width == w, () {
              width = w;
              _load();
            }),
        ],
      ),
      const SizedBox(height: 13),
      Wrap(
        spacing: 6,
        children: [
          for (int i = 0; i < names.length; i++)
            _choice(names[i], method == i, () {
              setState(() => method = i);
              _request();
            }),
        ],
      ),
      const SizedBox(height: 10),
      Text(
        method == 3
            ? 'Runtime shaders blur the photo and a Flutter text widget. The benchmark measures the native filters.'
            : 'Metal texture  ·  $width × ${width * 9 ~/ 16}  ·  Clamped edges',
        style: const TextStyle(color: muted, height: 1.4, fontSize: 13),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 910;
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(wide ? 28 : 16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1270),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.blur_on_rounded, size: 37, color: mint),
                      const SizedBox(width: 9),
                      const Text(
                        'HyperBlur',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          letterSpacing: -.8,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Text(
                        'Flutter',
                        style: TextStyle(
                          color: purple,
                          fontWeight: FontWeight.w500,
                          fontSize: 19,
                        ),
                      ),
                      const Spacer(),
                      if (metal != null &&
                          MediaQuery.sizeOf(context).width > 480)
                        Text(
                          metal!.device,
                          style: const TextStyle(color: muted, fontSize: 14),
                        ),
                    ],
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 18),
                    child: Divider(color: stroke, height: 1),
                  ),
                  if (wide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _preview()),
                        const SizedBox(width: 30),
                        SizedBox(width: 326, child: _controls()),
                      ],
                    )
                  else ...[
                    _preview(),
                    const SizedBox(height: 24),
                    _controls(),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
