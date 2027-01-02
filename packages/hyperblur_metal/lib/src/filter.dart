import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_shaders/flutter_shaders.dart';

/// Flutter runtime-shader implementation of the Metal Lab kernel for a
/// ui.Image. Reuse one instance per painter. No CPU pixel readback.
class HyperBlurPainter {
  HyperBlurPainter._(List<ui.FragmentProgram> programs)
    : _passes = [
        for (final index in [0, 1, 2, 2]) programs[index].fragmentShader(),
      ];

  final List<ui.FragmentShader> _passes;
  bool _disposed = false;
  static Future<List<ui.FragmentProgram>>? _programs;
  double? _strength;
  int _step = 8;

  static Future<HyperBlurPainter> load() async {
    final programs = await (_programs ??= Future.wait([
      for (final name in ['reduce', 'grid', 'axis'])
        ui.FragmentProgram.fromAsset(
          'packages/hyperblur_metal/shaders/$name.frag',
        ),
    ]));
    return HyperBlurPainter._(programs);
  }

  void _configure(double strength) {
    if (_strength == strength) return;
    if (!strength.isFinite || strength < 12 || strength > 80) {
      throw RangeError.range(strength, 12, 80, 'strength');
    }
    final stride = math.max(1, (strength / 24).round());
    _step = stride * 8;
    final variance = (strength * strength - 13.75 - _step * _step / 6) / 64;
    final count = (1.65 * math.sqrt(variance)).ceil();
    final offsets = <double>[], weights = <double>[];
    double total = 0;
    for (int i = 0; i < count; i++) {
      final x = 2 * i + 0.5;
      final a = math.exp(-x * x / (2 * variance));
      final b = math.exp(-(x + 1) * (x + 1) / (2 * variance));
      offsets.add(x + b / (a + b));
      weights.add(a + b);
      total += 2 * (a + b);
    }
    for (int axis = 0; axis < 2; axis++) {
      final shader = _passes[2 + axis]
        ..setFloat(2, axis == 0 ? 1 : 0)
        ..setFloat(3, axis == 0 ? 0 : 1)
        ..setFloat(4, stride.toDouble())
        ..setFloat(5, count.toDouble());
      for (int i = 0; i < 18; i++) {
        shader
          ..setFloat(6 + 2 * i, i < count ? offsets[i] : 0)
          ..setFloat(7 + 2 * i, i < count ? weights[i] / total : 0);
      }
    }
    _strength = strength;
  }

  ui.Image _pass(int index, ui.Image input, int w, int h) {
    final shader = _passes[index]
      ..setFloat(0, input.width.toDouble())
      ..setFloat(1, input.height.toDouble())
      ..setImageSampler(0, input, filterQuality: ui.FilterQuality.low);
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()
        ..shader = shader
        ..blendMode = ui.BlendMode.src,
    );
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(w, h);
    } finally {
      picture.dispose();
    }
  }

  /// Draw the entire source scaled to [destination]. [strength] uses source
  /// pixels. The caller retains ownership of [source].
  void draw(
    ui.Canvas canvas,
    ui.Image source,
    ui.Rect destination, {
    double strength = 32,
  }) {
    if (_disposed) throw StateError('Painter is disposed');
    if (destination.isEmpty) return;
    _configure(strength);
    final w = source.width, h = source.height;
    final rows = (h + 7) ~/ 8 + 4, cols = (w + _step - 1) ~/ _step + 3;
    final images = <ui.Image>[];
    try {
      images.add(_pass(0, source, (w + 3) ~/ 4 + 8, (h + 3) ~/ 4 + 8));
      images.add(_pass(1, images.last, (w + 7) ~/ 8 + 4, rows));
      images.add(_pass(2, images.last, cols, rows));
      images.add(_pass(3, images.last, cols, (h + _step - 1) ~/ _step + 3));
      canvas.save();
      try {
        canvas.clipRect(destination, doAntiAlias: false);
        canvas.translate(destination.left, destination.top);
        canvas.scale(
          destination.width * _step / w,
          destination.height * _step / h,
        );
        canvas.drawImage(
          images.last,
          const Offset(-1.5, -1.5),
          ui.Paint()..filterQuality = ui.FilterQuality.low,
        );
      } finally {
        canvas.restore();
      }
    } finally {
      for (final image in images) {
        image.dispose();
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final shader in _passes) {
      shader.dispose();
    }
  }
}

/// Blur an arbitrary Flutter-painted child. [sigma] is in logical pixels.
/// Uses the shader port at 12–80 physical pixels, and ImageFiltered while
/// loading, on shader load failure, or outside that range. Zero disables it.
/// Platform views cannot be captured by the sampler.
class HyperBlurFilter extends StatefulWidget {
  const HyperBlurFilter({
    super.key,
    required this.child,
    this.sigma = 16,
    this.enabled = true,
  }) : assert(sigma >= 0 && sigma < double.infinity);
  final Widget child;
  final double sigma;
  final bool enabled;

  @override
  State<HyperBlurFilter> createState() => _FilterState();
}

class _FilterState extends State<HyperBlurFilter> {
  HyperBlurPainter? _painter;
  bool _requested = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadIfNeeded();
  }

  @override
  void didUpdateWidget(HyperBlurFilter oldWidget) {
    super.didUpdateWidget(oldWidget);
    _loadIfNeeded();
  }

  void _loadIfNeeded() {
    if (_requested || !widget.enabled || widget.sigma <= 0) return;
    _requested = true;
    HyperBlurPainter.load().then(
      (painter) {
        if (mounted) {
          setState(() => _painter = painter);
        } else {
          painter.dispose();
        }
      },
      onError: (Object error, StackTrace stack) {
        debugPrint('HyperBlurFilter fell back to ImageFiltered: $error');
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final sigma = widget.sigma;
    final strength = sigma * MediaQuery.devicePixelRatioOf(context);
    final painter = _painter;
    final enabled = widget.enabled && sigma > 0 && sigma.isFinite;
    final custom =
        enabled && painter != null && strength >= 12 && strength <= 80;
    return AnimatedSampler(
      (image, size, canvas) =>
          painter!.draw(canvas, image, Offset.zero & size, strength: strength),
      enabled: custom,
      child: ImageFiltered(
        enabled: enabled && !custom,
        imageFilter: ui.ImageFilter.blur(
          sigmaX: enabled ? sigma : 0,
          sigmaY: enabled ? sigma : 0,
          tileMode: ui.TileMode.clamp,
        ),
        child: widget.child,
      ),
    );
  }

  @override
  void dispose() {
    _painter?.dispose();
    super.dispose();
  }
}
