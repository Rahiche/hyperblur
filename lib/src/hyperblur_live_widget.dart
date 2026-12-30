import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'hyperblur_atlas.dart';
import 'hyperblur_shaders.dart';

/// A single full-resolution surface for live content and glass.
///
/// Place in a bounded box. Both callbacks see local logical coordinates.
/// On every paint, the current background is drawn once into an image,
/// which supplies both the unblurred display and the five-level blur.
/// The background stays visible while shaders load or if unavailable.
/// No previous frame is used. See [HyperBlurLive.image] for existing images.
class HyperBlurLive extends StatefulWidget {
  const HyperBlurLive({
    super.key,
    required void Function(ui.Canvas, ui.Size) paintBackground,
    required this.paintGlass,
    this.repaint,
    this.pipeline,
  }) : _paint = paintBackground,
       _source = null;

  /// The source returns the current image synchronously at paint time.
  /// Ownership stays with the caller. The image fills the destination.
  /// Provide a matching aspect ratio to keep blur widths isotropic.
  const HyperBlurLive.image({
    super.key,
    required ui.Image Function() source,
    required this.paintGlass,
    this.repaint,
    this.pipeline,
  }) : _source = source,
       _paint = null;

  final void Function(ui.Canvas, ui.Size)? _paint;
  final ui.Image Function()? _source;

  /// Paint all panels using the same atlas. Widths are in source pixels.
  /// The atlas is valid only during this callback. The widget disposes it.
  final void Function(ui.Canvas canvas, ui.Size size, HyperBlurAtlas atlas)
  paintGlass;

  /// For example, an animation controller or a frame-ready notifier.
  /// A notification repaints without rebuilding the widget tree.
  final Listenable? repaint;

  /// Optional caller-owned pipeline. Omit for five dense levels covering
  /// 48–104 physical pixels. Reuse the pipeline across frames.
  final HyperBlurAtlasPipeline? pipeline;

  @override
  State<HyperBlurLive> createState() => _LiveState();
}

class _LiveState extends State<HyperBlurLive> {
  HyperBlurAtlasPipeline? _owned;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    if (HyperBlurShaders.atlasProgram != null &&
        HyperBlurShaders.downsampleProgram != null &&
        HyperBlurShaders.blockProgram != null &&
        HyperBlurShaders.sparseProgram != null) {
      _ready = true;
      return;
    }
    HyperBlurShaders.warmUp().then((_) {
      if (mounted &&
          HyperBlurShaders.atlasProgram != null &&
          HyperBlurShaders.downsampleProgram != null) {
        setState(() {
          _ready = true;
        });
      }
    });
  }

  @override
  void didUpdateWidget(HyperBlurLive oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pipeline != null) {
      _owned?.dispose();
      _owned = null;
    }
  }

  @override
  void dispose() {
    _owned?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pipeline =
        widget.pipeline ??
        (_owned ??= HyperBlurAtlasPipeline.continuous(
          levels: 5,
          bilinearReduction: true,
        ));
    return RepaintBoundary(
      child: CustomPaint(
        size: ui.Size.infinite,
        painter: _LivePaint(
          widget,
          _ready ? pipeline : null,
          MediaQuery.devicePixelRatioOf(context),
        ),
        willChange: true,
      ),
    );
  }
}

class _LivePaint extends CustomPainter {
  _LivePaint(this.config, this.pipeline, this.dpr)
    : super(repaint: config.repaint);
  final HyperBlurLive config;
  final HyperBlurAtlasPipeline? pipeline;
  final double dpr;

  @override
  void paint(ui.Canvas canvas, ui.Size size) {
    if (size.isEmpty) return;
    final dst = ui.Offset.zero & size;
    final source = config._source?.call();
    final bank = pipeline;
    canvas.save();
    try {
      canvas.clipRect(dst, doAntiAlias: false);
      if (bank == null) {
        if (source != null) {
          canvas.drawImageRect(
            source,
            ui.Rect.fromLTWH(
              0,
              0,
              source.width.toDouble(),
              source.height.toDouble(),
            ),
            dst,
            ui.Paint()..filterQuality = ui.FilterQuality.none,
          );
        } else {
          config._paint!(canvas, size);
        }
        return;
      }
      final w = (size.width * dpr).ceil(), h = (size.height * dpr).ceil();
      final frame = source == null
          ? HyperBlurLiveFrame.record(
              bank,
              width: w,
              height: h,
              paint: (c) {
                c.scale(w / size.width, h / size.height);
                config._paint!(c, size);
              },
            )
          : HyperBlurLiveFrame.fromImage(bank, source);
      try {
        frame.drawBackground(canvas, dst);
        config.paintGlass(canvas, size, frame.atlas);
      } finally {
        frame.dispose();
      }
    } finally {
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_LivePaint oldDelegate) => true;
}
