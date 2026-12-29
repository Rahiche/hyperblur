// Run this entry point in profile mode. FrameTiming measures Flutter stages,
// including the moving background and the panels. It does not measure scanout.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:hyperblur/hyperblur.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await HyperBlurShaders.warmUp(strict: true);
  runApp(const MaterialApp(debugShowCheckedModeBanner: false, home: _Cases()));
}

enum _Mode {
  ungrouped,
  grouped,
  sharedFilter,
  fast,
  balanced,
  temporal,
  dense,
  batch,
  coverage,
  spectral,
  cached,
  cachedSpectral,
  fitted,
  fittedSpectral,
}

class _Cases extends StatefulWidget {
  const _Cases();
  @override
  State<_Cases> createState() => _CasesState();
}

class _CasesState extends State<_Cases> with SingleTickerProviderStateMixin {
  late final AnimationController motion;
  static const phaseStudy = bool.fromEnvironment('HB_PHASE');
  final cases = [
    if (phaseStudy)
      for (int repeat = 0; repeat < 3; repeat++)
        for (final count in [1, 16])
          for (final mode in [
            _Mode.coverage,
            _Mode.spectral,
            _Mode.cached,
            _Mode.cachedSpectral,
            _Mode.fitted,
            _Mode.fittedSpectral,
          ])
            (count, mode, false)
    else
      for (final count in [1, 4, 16, 32])
        for (final overlap in [false, true])
          for (final mode in _Mode.values.take(_Mode.coverage.index + 1))
            if (!overlap || (count == 16 && mode != _Mode.grouped))
              (count, mode, overlap),
  ]..shuffle(math.Random(42));
  final samples = <ui.FrameTiming>[];
  static const warmup = 30, measured = 90;
  int index = 0;
  static const sigma = 32.0;

  @override
  void initState() {
    super.initState();
    motion = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat();
    SchedulerBinding.instance.addTimingsCallback(record);
  }

  void record(List<ui.FrameTiming> batch) {
    if (!mounted || index == cases.length) return;
    samples.addAll(batch);
    if (samples.length < warmup + measured) return;
    final frames = samples.skip(warmup).take(measured);
    final uiTime = frames.map((f) => f.buildDuration.inMicroseconds).toList();
    final rasterTime = frames
        .map((f) => f.rasterDuration.inMicroseconds)
        .toList();
    final view = View.of(context);
    final (count, mode, overlap) = cases[index];
    final record = {
      'mode': mode.name,
      'cards': count,
      'overlap': overlap,
      'sigma': sigma,
      'width': view.physicalSize.width,
      'height': view.physicalSize.height,
      'dpr': view.devicePixelRatio,
      'uiUs': uiTime,
      'rasterUs': rasterTime,
    };
    // One machine-readable record per case.
    debugPrintSynchronously('HB_FRAME_DATA ${jsonEncode(record)}');
    samples.clear();
    setState(() => index++);
    if (index == cases.length) {
      motion.stop();
      debugPrintSynchronously('HB_COMPLETE');
    }
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(record);
    motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (index == cases.length) {
      return const Center(child: Text('Frame capture complete'));
    }
    final (count, mode, overlap) = cases[index];
    final tier = switch (mode) {
      _Mode.fast => HyperBlurTier.fast,
      _Mode.temporal => HyperBlurTier.temporal,
      _Mode.dense => HyperBlurTier.exact,
      _ => HyperBlurTier.balanced,
    };
    final shared =
        mode != _Mode.grouped &&
        mode != _Mode.ungrouped &&
        mode != _Mode.sharedFilter;
    final background = CustomPaint(
      painter: _Scene(motion),
      size: Size.infinite,
    );
    final filter = ui.ImageFilter.blur(
      sigmaX: sigma,
      sigmaY: sigma,
      tileMode: TileMode.clamp,
    );
    final cols = count == 32 ? 8 : math.sqrt(count).round();
    final panels = LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth / cols, h = box.maxHeight / (count ~/ cols);
        final step = overlap ? .7 : 1.0;
        double x(int i) => (i % cols + .1) * w * step;
        double y(int i) => (i ~/ cols + .1) * h * step;
        final regions = [
          for (int i = 0; i < count; i++)
            RRect.fromRectAndRadius(
              Rect.fromLTWH(x(i), y(i), .8 * w, .8 * h),
              Radius.zero,
            ),
        ];
        if (mode == _Mode.batch || mode == _Mode.coverage || phaseStudy) {
          return HyperBlurPanelGroup(regions: regions);
        }
        if (mode == _Mode.sharedFilter) {
          return ClipPath(
            clipper: _Regions(regions),
            child: ImageFiltered(imageFilter: filter, child: background),
          );
        }
        return Stack(
          children: [
            for (int i = 0; i < count; i++)
              Positioned(
                left: x(i),
                top: y(i),
                width: .8 * w,
                height: .8 * h,
                child: shared
                    ? const HyperBlurCard(
                        tintStrength: 0,
                        saturationBoost: 0,
                        specularStrength: 0,
                        borderRadius: BorderRadius.zero,
                        borderWidth: 0,
                        padding: EdgeInsets.zero,
                        child: SizedBox.expand(),
                      )
                    : ClipRect(
                        child: mode == _Mode.grouped
                            ? BackdropFilter.grouped(
                                filter: filter,
                                child: const SizedBox.expand(),
                              )
                            : BackdropFilter(
                                filter: filter,
                                child: const SizedBox.expand(),
                              ),
                      ),
              ),
          ],
        );
      },
    );
    return KeyedSubtree(
      key: ValueKey(index),
      child: shared
          ? HyperBlurScope(
              sigma: sigma,
              tier: tier,
              updateEveryFrame: true,
              sampleFullImage: mode == _Mode.coverage || phaseStudy,
              sampling:
                  mode == _Mode.spectral ||
                      mode == _Mode.cachedSpectral ||
                      mode == _Mode.fittedSpectral
                  ? HyperBlurSampling.spectral
                  : HyperBlurSampling.complementary,
              reconstruction: switch (mode) {
                _Mode.cached ||
                _Mode.cachedSpectral => HyperBlurReconstruction.cached,
                _Mode.fitted ||
                _Mode.fittedSpectral => HyperBlurReconstruction.fitted,
                _ => HyperBlurReconstruction.cubic,
              },
              background: background,
              overlay: panels,
            )
          : BackdropGroup(
              child: Stack(
                fit: StackFit.expand,
                children: [background, panels],
              ),
            ),
    );
  }
}

class _Scene extends CustomPainter {
  _Scene(this.motion) : super(repaint: motion);
  final Animation<double> motion;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(const Color(0xff101634), BlendMode.src);
    final paint = Paint();
    final angle = motion.value * 2 * math.pi;
    for (int i = 0; i < 100; i++) {
      paint.color = HSVColor.fromAHSV(1, (i * 71) % 360.0, .78, .9).toColor();
      final x = ((i * 0.61803398) % 1 + .06 * math.cos(angle + i)) * size.width;
      final y =
          ((i * 0.41421356) % 1 + .08 * math.sin(angle + i)) * size.height;
      canvas.drawCircle(
        Offset(x, y),
        size.shortestSide * (i % 8 + 1) / 75,
        paint,
      );
    }
    paint.color = Colors.white;
    for (int i = 0; i < 16; i++) {
      final y = size.height * i / 16 + 10 * math.sin(angle);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_Scene oldDelegate) => oldDelegate.motion != motion;
}

class _Regions extends CustomClipper<Path> {
  const _Regions(this.rects);
  final List<RRect> rects;
  @override
  Path getClip(Size size) {
    final path = Path();
    for (final r in rects) {
      path.addRRect(r);
    }
    return path;
  }

  @override
  bool shouldReclip(_Regions oldClipper) => oldClipper.rects != rects;
}
