import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import 'hyperblur_pipeline.dart';
import 'hyperblur_shaders.dart';
import 'hyperblur_tier.dart';

/// Controller that notifies a [HyperBlurScope] when its live background needs
/// its tiny coarse field refreshed (e.g. on scroll or animation tick).
class HyperBlurScopeController extends ChangeNotifier {
  ui.Offset _pendingShift = ui.Offset.zero;

  /// Accumulated pixel shift since the last coarse update (for temporal EMA).
  ui.Offset consumeShift() {
    final s = _pendingShift;
    _pendingShift = ui.Offset.zero;
    return s;
  }

  /// Requests a coarse-field refresh on the next frame.
  ///
  /// Pass [scrollDelta] when scrolling a feed or panning a map so temporal
  /// reprojection can align history. Positive values sample farther right or down.
  void markNeedsCapture([ui.Offset scrollDelta = ui.Offset.zero]) {
    _pendingShift += scrollDelta;
    notifyListeners();
  }
}

class _HyperBlurScopeHandle {
  const _HyperBlurScopeHandle({
    required this.fieldNotifier,
    required this.scopeKey,
    required this.fallbackSigma,
  });

  final ValueNotifier<HyperBlurCoarseField?> fieldNotifier;
  final GlobalKey scopeKey;
  final ValueNotifier<double?> fallbackSigma;
}

class _HyperBlurInherited extends InheritedWidget {
  const _HyperBlurInherited({required this.handle, required super.child});

  final _HyperBlurScopeHandle handle;

  @override
  bool updateShouldNotify(covariant _HyperBlurInherited oldWidget) {
    return oldWidget.handle != handle;
  }
}

/// Captures a named background after paint and shares its blurred field.
/// Child cards share the scope's sigma and tier and repaint on field changes.
class HyperBlurScope extends StatefulWidget {
  /// Creates a shared coarse-lattice blur scope separating [background] from
  /// translucent [overlay] cards.
  const HyperBlurScope({
    super.key,
    required this.background,
    required this.overlay,
    this.sigma = 32.0,
    this.tier = HyperBlurTier.balanced,
    this.updateEveryFrame = false,
    this.captureStride = 1,
    this.sampleFullImage = false,
    this.sampling = HyperBlurSampling.complementary,
    this.reconstruction = HyperBlurReconstruction.cubic,
    this.controller,
  });

  /// Capture the background at the device resolution and run the image
  /// pipeline's sampler. Costs a full-size capture. At scale 32, balanced
  /// and temporal sample sixteen 2×2 footprints in each source tile.
  final bool sampleFullImage;

  /// Placement for full-resolution balanced and temporal images at scale 32.
  final HyperBlurSampling sampling;

  /// Display strategy at scale 32. Cached modes add a pass and memory
  /// per update. Profile on the target device.
  final HyperBlurReconstruction reconstruction;

  /// Live background layer (feed, photo, video, map, or 3D scene) to blur.
  final Widget background;

  /// Foreground layer containing any number of [HyperBlurCard] widgets.
  final Widget overlay;

  /// Shared Gaussian blur radius in logical pixels.
  final double sigma;

  /// Quality tier (enables 3×3 variance-clamped temporal EMA when
  /// [HyperBlurTier.temporal] is selected).
  final HyperBlurTier tier;

  /// When `true`, updates the shared coarse field on display vsyncs
  /// (ideal for animated backgrounds, games, or live video).
  final bool updateEveryFrame;

  /// Frame stride between background coarse captures when [updateEveryFrame]
  /// is `true` (`1` = every vsync, `2` = every 2nd vsync).
  final int captureStride;

  /// Optional controller to trigger refreshes on demand (e.g. scroll listeners).
  final HyperBlurScopeController? controller;

  static _HyperBlurScopeHandle? _maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<_HyperBlurInherited>()
        ?.handle;
  }

  /// Returns `true` when an ancestor [HyperBlurScope] is present in [context].
  static bool hasScope(BuildContext context) {
    return context.getInheritedWidgetOfExactType<_HyperBlurInherited>() != null;
  }

  @override
  State<HyperBlurScope> createState() => _HyperBlurScopeState();
}

class _HyperBlurScopeState extends State<HyperBlurScope>
    with SingleTickerProviderStateMixin {
  final GlobalKey _boundaryKey = GlobalKey();
  final HyperBlurPipeline _pipeline = HyperBlurPipeline();
  final ValueNotifier<HyperBlurCoarseField?> _fieldNotifier =
      ValueNotifier<HyperBlurCoarseField?>(null);
  final _fallbackSigma = ValueNotifier<double?>(null);
  late final _HyperBlurScopeHandle _handle = _HyperBlurScopeHandle(
    fieldNotifier: _fieldNotifier,
    scopeKey: _boundaryKey,
    fallbackSigma: _fallbackSigma,
  );

  bool _captureScheduled = false;
  late final Ticker _ticker = createTicker((_) {
    final stride = widget.captureStride < 1 ? 1 : widget.captureStride;
    if (++_tickCount % stride == 0) _scheduleCapture();
  });
  ui.Offset _scrollShift = ui.Offset.zero;
  double _dpr = 1;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    if (_dpr != dpr) {
      _dpr = dpr;
      _pipeline.resetHistory();
      _scheduleCapture();
    }
  }

  int _tickCount = 0;

  @override
  void initState() {
    super.initState();
    HyperBlurShaders.warmUp().then((_) {
      if (!mounted) return;
      if (!_pipeline.ensureShadersReady() ||
          HyperBlurShaders.downsampleProgram == null ||
          HyperBlurShaders.reconstructProgram == null) {
        _fallbackSigma.value = widget.sigma;
      } else {
        _scheduleCapture();
      }
    });
    widget.controller?.addListener(_onControllerNotify);
    _syncTicker();
    _scheduleCapture();
  }

  @override
  void didUpdateWidget(covariant HyperBlurScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_onControllerNotify);
      widget.controller?.addListener(_onControllerNotify);
    }
    if (oldWidget.updateEveryFrame != widget.updateEveryFrame) {
      _syncTicker();
    }
    if (oldWidget.reconstruction != widget.reconstruction ||
        oldWidget.sampling != widget.sampling ||
        oldWidget.sampleFullImage != widget.sampleFullImage ||
        oldWidget.background != widget.background ||
        oldWidget.sigma != widget.sigma ||
        oldWidget.controller != widget.controller ||
        oldWidget.tier != widget.tier ||
        oldWidget.updateEveryFrame != widget.updateEveryFrame) {
      if (oldWidget.sampleFullImage != widget.sampleFullImage ||
          oldWidget.background != widget.background ||
          oldWidget.controller != widget.controller ||
          oldWidget.updateEveryFrame != widget.updateEveryFrame) {
        _scrollShift = ui.Offset.zero;
        _pipeline.resetHistory();
      }
      _scheduleCapture();
    }
  }

  void _onControllerNotify() {
    _scheduleCapture();
  }

  void _syncTicker() {
    _tickCount = 0;
    if (widget.updateEveryFrame && !_ticker.isActive) {
      _ticker.start();
    } else if (!widget.updateEveryFrame && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _scheduleCapture() {
    if (_captureScheduled || !mounted) return;
    _captureScheduled = true;
    WidgetsBinding.instance.ensureVisualUpdate();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _captureScheduled = false;
      _captureCoarseField();
    });
  }

  void _captureCoarseField() {
    if (!mounted) return;
    final ctx = _boundaryKey.currentContext;
    if (ctx == null) return;
    final renderObj = ctx.findRenderObject();
    if (renderObj is! RenderRepaintBoundary || !renderObj.hasSize) return;
    if (renderObj.debugNeedsPaint) {
      _scheduleCapture();
      return;
    }

    final logicalSize = renderObj.size;
    if (logicalSize.isEmpty) return;

    final dpr = _dpr;
    final physicalSize = Size(
      logicalSize.width * dpr,
      logicalSize.height * dpr,
    );
    final physicalSigma = (widget.sigma * dpr).clamp(1.0, 512.0);
    final grid = HyperBlurMath.coarseGrid(physicalSize, physicalSigma);

    final captureScale = widget.sampleFullImage
        ? 1
        : HyperBlurMath.captureScale(widget.tier, grid.scale);
    if (_fallbackSigma.value != null) {
      _fallbackSigma.value = widget.sigma;
      return;
    }
    if (!_pipeline.ensureShadersReady() ||
        HyperBlurShaders.downsampleProgram == null) {
      return;
    }
    final raw = renderObj.toImageSync(pixelRatio: dpr / captureScale);
    final shift = widget.controller?.consumeShift() ?? _scrollShift;
    _scrollShift = ui.Offset.zero;
    HyperBlurCoarseField? nextField;
    try {
      nextField = widget.sampleFullImage
          ? _pipeline.processImage(
              raw,
              sigma: physicalSigma,
              tier: widget.tier,
              preserveEdges: true,
              sampling: widget.sampling,
              reconstruction: widget.reconstruction,
              linearLight: false,
              shiftPixels: shift * dpr,
            )
          : _pipeline.processCoarseCapture(
              raw,
              physicalSourceSize: physicalSize,
              sigma: physicalSigma,
              grid: grid,
              captureScale: captureScale,
              reconstruction: widget.reconstruction,
              useTemporal: widget.tier == HyperBlurTier.temporal,
              shiftPixels: shift * dpr,
            );
    } finally {
      raw.dispose();
    }
    if (nextField == null) return;
    final prev = _fieldNotifier.value;
    _fieldNotifier.value = nextField;
    if (prev != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => prev.dispose());
    }
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_onControllerNotify);
    _ticker.dispose();
    _fieldNotifier.value?.dispose();
    _fallbackSigma.dispose();
    _fieldNotifier.dispose();
    _pipeline.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _HyperBlurInherited(
      handle: _handle,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification is ScrollUpdateNotification &&
                  notification.depth == 0) {
                if (widget.controller == null) {
                  final delta = notification.scrollDelta ?? 0;
                  _scrollShift += switch (notification.metrics.axisDirection) {
                    AxisDirection.up => Offset(0, -delta),
                    AxisDirection.down => Offset(0, delta),
                    AxisDirection.left => Offset(-delta, 0),
                    AxisDirection.right => Offset(delta, 0),
                  };
                }
                _scheduleCapture();
              }
              return false;
            },
            child: NotificationListener<SizeChangedLayoutNotification>(
              onNotification: (_) {
                _scheduleCapture();
                return false;
              },
              child: SizeChangedLayoutNotifier(
                child: RepaintBoundary(
                  key: _boundaryKey,
                  child: widget.background,
                ),
              ),
            ),
          ),
          widget.overlay,
        ],
      ),
    );
  }
}

/// A glass card sampling the shared field from its ancestor [HyperBlurScope].
class HyperBlurCard extends StatefulWidget {
  /// Creates a frosted glass card using the nearest shared field.
  const HyperBlurCard({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(24)),
    this.tintColor = const Color(0xFFEAF4FF),
    this.tintStrength = 0.14,
    this.specularStrength = 0.75,
    this.saturationBoost = 0.18,
    this.borderColor = const Color(0x55FFFFFF),
    this.borderWidth = 1.0,
    this.padding = const EdgeInsets.all(20),
    this.dither = false,
  });

  /// Content rendered inside the glass card.
  final Widget child;

  /// Corner radius of the glass card.
  final BorderRadiusGeometry borderRadius;

  /// Frosted tint color mixed into the reconstructed backdrop.
  final Color tintColor;

  /// Tint blend strength in `[0.0, 1.0]`.
  final double tintStrength;

  /// Top-edge specular sheen strength in `[0.0, 1.0]`.
  final double specularStrength;

  /// Color vibrancy boost in `[-1.0, 1.0]`.
  final double saturationBoost;

  /// Hairline glass edge highlight color.
  final Color borderColor;

  /// Hairline border width.
  final double borderWidth;

  /// Inner padding around [child].
  final EdgeInsetsGeometry padding;

  /// Enables triangular IGN debanding.
  final bool dither;

  @override
  State<HyperBlurCard> createState() => _HyperBlurCardState();
}

class _HyperBlurCardState extends State<HyperBlurCard> {
  final GlobalKey _cardKey = GlobalKey();
  ui.FragmentShader? _reconstructShader;

  @override
  void initState() {
    super.initState();
    final prog = HyperBlurShaders.reconstructProgram;
    if (prog != null) {
      _reconstructShader = prog.fragmentShader();
    } else {
      HyperBlurShaders.loadReconstruct().then((p) {
        if (!mounted || p == null) return;
        setState(() {
          _reconstructShader = p.fragmentShader();
        });
      });
    }
  }

  @override
  void dispose() {
    _reconstructShader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final handle = HyperBlurScope._maybeOf(context);
    final content = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: widget.borderRadius,
        border: widget.borderWidth > 0
            ? Border.all(color: widget.borderColor, width: widget.borderWidth)
            : null,
      ),
      child: Padding(padding: widget.padding, child: widget.child),
    );

    final child = CustomPaint(
      key: _cardKey,
      painter: _HyperBlurCardPainter(
        shader: _reconstructShader,
        handle: handle,
        cardKey: _cardKey,
        tintColor: widget.tintColor,
        tintStrength: widget.tintStrength,
        specularStrength: widget.specularStrength,
        saturationBoost: widget.saturationBoost,
        dither: widget.dither,
      ),
      child: content,
    );

    final body = handle == null
        ? child
        : ValueListenableBuilder<double?>(
            valueListenable: handle.fallbackSigma,
            child: child,
            builder: (context, sigma, card) => sigma == null
                ? card!
                : BackdropFilter(
                    filter: ui.ImageFilter.blur(
                      sigmaX: sigma,
                      sigmaY: sigma,
                      tileMode: TileMode.clamp,
                    ),
                    child: card!,
                  ),
          );
    if (widget.borderRadius == BorderRadius.zero) {
      return ClipRect(child: body);
    }
    return ClipRRect(borderRadius: widget.borderRadius, child: body);
  }
}

class _HyperBlurCardPainter extends CustomPainter {
  _HyperBlurCardPainter({
    required this.shader,
    required this.handle,
    required this.cardKey,
    required this.tintColor,
    required this.tintStrength,
    required this.specularStrength,
    required this.saturationBoost,
    required this.dither,
  }) : super(repaint: handle?.fieldNotifier);

  final ui.FragmentShader? shader;
  final _HyperBlurScopeHandle? handle;
  final GlobalKey cardKey;
  final Color tintColor;
  final double tintStrength;
  final double specularStrength;
  final double saturationBoost;
  final bool dither;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final field = handle?.fieldNotifier.value;
    final s = shader;
    if (field == null || s == null || handle == null) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..color = tintColor.withValues(
            alpha: (tintStrength * 0.6).clamp(0.0, 0.35),
          ),
      );
      return;
    }

    double u0 = 0.0;
    double v0 = 0.0;
    double uSpan = 1.0;
    double vSpan = 1.0;
    double crossX = 0, crossY = 0;

    final scopeBox =
        handle!.scopeKey.currentContext?.findRenderObject() as RenderBox?;
    final cardBox = cardKey.currentContext?.findRenderObject() as RenderBox?;
    if (scopeBox != null &&
        cardBox != null &&
        scopeBox.hasSize &&
        !scopeBox.size.isEmpty) {
      // The background and card are siblings, so go through global space.
      Offset toScope(Offset point) =>
          scopeBox.globalToLocal(cardBox.localToGlobal(point));
      final offsetInScope = toScope(Offset.zero);
      final xAxis = toScope(Offset(size.width, 0)) - offsetInScope;
      final yAxis = toScope(Offset(0, size.height)) - offsetInScope;
      final sw = scopeBox.size.width;
      final sh = scopeBox.size.height;
      u0 = (offsetInScope.dx / sw) * field.grid.uvScaleX;
      v0 = (offsetInScope.dy / sh) * field.grid.uvScaleY;
      uSpan = (xAxis.dx / sw) * field.grid.uvScaleX;
      crossX = yAxis.dx / sw * field.grid.uvScaleX;
      crossY = xAxis.dy / sh * field.grid.uvScaleY;
      vSpan = (yAxis.dy / sh) * field.grid.uvScaleY;
    } else {
      uSpan = field.grid.uvScaleX;
      vSpan = field.grid.uvScaleY;
    }

    final w = field.image.width, h = field.image.height;
    final sx = field.grid.width * field.subdivisions / w;
    final sy = field.grid.height * field.subdivisions / h;
    u0 = u0 * sx + field.textureOrigin / w;
    v0 = v0 * sy + field.textureOrigin / h;
    uSpan *= sx;
    vSpan *= sy;
    crossX *= sx;
    crossY *= sy;

    // A plain, axis-aligned region can sample the cached field directly.
    // Draw the entire texture through the clip to retain neighboring texels.
    if (field.subdivisions > 1 &&
        crossX == 0 &&
        crossY == 0 &&
        u0 >= 0 &&
        v0 >= 0 &&
        uSpan > 0 &&
        vSpan > 0 &&
        u0 + uSpan <= 1 &&
        v0 + vSpan <= 1 &&
        !field.linearLight &&
        !dither &&
        tintStrength * tintColor.a == 0 &&
        saturationBoost == 0 &&
        specularStrength == 0) {
      canvas.save();
      canvas.clipRect(Offset.zero & size);
      canvas.translate(-u0 * size.width / uSpan, -v0 * size.height / vSpan);
      canvas.scale(size.width / (uSpan * w), size.height / (vSpan * h));
      canvas.drawImage(
        field.image,
        Offset.zero,
        Paint()..filterQuality = FilterQuality.low,
      );
      canvas.restore();
      return;
    }

    s.setFloat(0, size.width);
    s.setFloat(1, size.height);
    s.setFloat(2, field.image.width.toDouble());
    s.setFloat(3, field.image.height.toDouble());
    s.setFloat(4, u0);
    s.setFloat(5, v0);
    s.setFloat(6, uSpan);
    s.setFloat(7, vSpan);

    final alpha = (tintStrength * tintColor.a).clamp(0.0, 1.0);
    s.setFloat(8, tintColor.r);
    s.setFloat(9, tintColor.g);
    s.setFloat(10, tintColor.b);
    s.setFloat(11, alpha);

    s.setFloat(12, specularStrength.clamp(0.0, 1.0));
    s.setFloat(13, saturationBoost.clamp(-1.0, 1.0));
    s.setFloat(14, field.linearLight ? 1.0 : 0.0);
    s.setFloat(15, dither ? 1.0 : 0.0);

    s.setFloat(16, crossX);
    s.setFloat(17, crossY);
    s.setFloat(18, field.subdivisions > 1 ? 1 : 0);
    s.setImageSampler(0, field.image);

    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = s
        ..filterQuality = FilterQuality.low,
    );
  }

  @override
  bool shouldRepaint(covariant _HyperBlurCardPainter oldDelegate) {
    return oldDelegate.handle != handle ||
        oldDelegate.shader != shader ||
        oldDelegate.tintColor != tintColor ||
        oldDelegate.tintStrength != tintStrength ||
        oldDelegate.specularStrength != specularStrength ||
        oldDelegate.saturationBoost != saturationBoost ||
        oldDelegate.dither != dither;
  }
}

/// Paint many glass regions with one field lookup pass. Coordinates are
/// local logical pixels. Place labels and controls above this widget in a
/// Stack. Overlaps show the same background once. Requires a bounded box.
class HyperBlurPanelGroup extends StatelessWidget {
  /// Creates a shared glass surface clipped to the union of [regions].
  HyperBlurPanelGroup({
    super.key,
    required Iterable<RRect> regions,
    this.tintColor = Colors.transparent,
    this.tintStrength = 0,
    this.saturationBoost = 0,
    this.dither = false,
  }) : regions = List.unmodifiable(regions);

  /// Rounded rectangles relative to the group.
  final List<RRect> regions;

  /// Color mixed into the surface.
  final Color tintColor;

  /// Fraction of tint to apply.
  final double tintStrength;

  /// Change in saturation.
  final double saturationBoost;

  /// Apply subtle debanding to the surface.
  final bool dither;

  @override
  Widget build(BuildContext context) {
    if (regions.isEmpty) return const SizedBox.shrink();
    return IgnorePointer(
      child: ClipPath(
        clipper: _PanelClipper(regions),
        child: HyperBlurCard(
          padding: EdgeInsets.zero,
          borderWidth: 0,
          borderRadius: BorderRadius.zero,
          specularStrength: 0,
          tintColor: tintColor,
          tintStrength: tintStrength,
          saturationBoost: saturationBoost,
          dither: dither,
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _PanelClipper extends CustomClipper<Path> {
  const _PanelClipper(this.regions);
  final List<RRect> regions;
  @override
  Path getClip(Size size) {
    final result = Path();
    for (final region in regions) {
      result.addRRect(region);
    }
    return result;
  }

  @override
  bool shouldReclip(_PanelClipper oldClipper) => oldClipper.regions != regions;
}
