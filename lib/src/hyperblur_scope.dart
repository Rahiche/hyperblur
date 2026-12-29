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
  /// reprojection aligns history without lag.
  void markNeedsCapture([ui.Offset scrollDelta = ui.Offset.zero]) {
    _pendingShift += scrollDelta;
    notifyListeners();
  }
}

class _HyperBlurScopeHandle {
  const _HyperBlurScopeHandle({
    required this.fieldNotifier,
    required this.scopeKey,
  });

  final ValueNotifier<HyperBlurCoarseField?> fieldNotifier;
  final GlobalKey scopeKey;
}

class _HyperBlurInherited extends InheritedWidget {
  const _HyperBlurInherited({
    required this.handle,
    required super.child,
  });

  final _HyperBlurScopeHandle handle;

  @override
  bool updateShouldNotify(covariant _HyperBlurInherited oldWidget) {
    return oldWidget.handle != handle;
  }
}

/// Zero-copy shared coarse-lattice blur scope.
///
/// Renders [background] ONCE into a tiny L1/L2-resident coarse GPU texture
/// (e.g. `120×68` = `31 KB` at 4K) and shares it with any number (`1..50+`) of
/// descendant [HyperBlurCard] widgets via a zero-rebuild [ValueNotifier] —
/// completely eliminating per-card [BackdropFilter] save-layer copies and
/// widget tree rebuild overhead.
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
    this.controller,
  });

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
  /// is `true` (`1` = every vsync, `2` = every 2nd vsync for half CPU cost
  /// on heavily blurred backgrounds).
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
    return context
            .getInheritedWidgetOfExactType<_HyperBlurInherited>() !=
        null;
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
  late final _HyperBlurScopeHandle _handle = _HyperBlurScopeHandle(
    fieldNotifier: _fieldNotifier,
    scopeKey: _boundaryKey,
  );

  bool _captureScheduled = false;
  Ticker? _ticker;
  int _tickCount = 0;

  @override
  void initState() {
    super.initState();
    HyperBlurShaders.warmUp().then((_) {
      if (mounted) _scheduleCapture();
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
    if (oldWidget.sigma != widget.sigma || oldWidget.tier != widget.tier) {
      _scheduleCapture();
    }
  }

  void _onControllerNotify() {
    _scheduleCapture();
  }

  void _syncTicker() {
    if (widget.updateEveryFrame && _ticker == null) {
      _ticker = createTicker((_) {
        _tickCount++;
        final stride = widget.captureStride < 1 ? 1 : widget.captureStride;
        if (_tickCount % stride == 0) {
          _scheduleCapture();
        }
      })..start();
    } else if (!widget.updateEveryFrame && _ticker != null) {
      _ticker!.dispose();
      _ticker = null;
    }
  }

  void _scheduleCapture() {
    if (_captureScheduled || !mounted) return;
    _captureScheduled = true;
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

    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final physicalSize = Size(
      logicalSize.width * dpr,
      logicalSize.height * dpr,
    );
    final physicalSigma = (widget.sigma * dpr).clamp(1.0, 512.0);
    final grid = HyperBlurMath.coarseGrid(physicalSize, physicalSigma);

    // Capture directly at coarse scale (dpr / S) — NEVER allocates full-res copy!
    final captureRatio = (dpr / grid.scale).clamp(0.01, dpr);
    ui.Image? rawCoarse;
    try {
      rawCoarse = renderObj.toImageSync(pixelRatio: captureRatio);
    } catch (_) {
      return;
    }

    final shiftLogical = widget.controller?.consumeShift() ?? ui.Offset.zero;
    final nextField = _pipeline.processCoarseCapture(
      rawCoarse,
      physicalSourceSize: physicalSize,
      sigma: physicalSigma,
      grid: grid,
      useTemporal: widget.tier == HyperBlurTier.temporal,
      shiftPixels: ui.Offset(shiftLogical.dx * dpr, shiftLogical.dy * dpr),
    );
    rawCoarse.dispose();

    if (nextField == null) return;
    final prev = _fieldNotifier.value;
    // Direct ValueNotifier repaint — ZERO widget tree rebuilds!
    _fieldNotifier.value = nextField;
    if (prev != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => prev.dispose());
    }
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_onControllerNotify);
    _ticker?.dispose();
    _fieldNotifier.value?.dispose();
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
              if (notification is ScrollUpdateNotification) {
                _scheduleCapture();
              }
              return false;
            },
            child: RepaintBoundary(
              key: _boundaryKey,
              child: widget.background,
            ),
          ),
          widget.overlay,
        ],
      ),
    );
  }
}

/// Zero-copy Liquid Glass card that samples its ancestor [HyperBlurScope]'s
/// tiny shared coarse texture using an exact C² Cubic B-Spline shader.
///
/// Costs zero [BackdropFilter] save-layers, zero extra GPU textures, and zero
/// widget tree rebuilds when the background animates.
class HyperBlurCard extends StatefulWidget {
  /// Creates a zero-copy shared-lattice frosted glass card.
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
      child: Padding(
        padding: widget.padding,
        child: widget.child,
      ),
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

    if (widget.borderRadius == BorderRadius.zero) {
      return ClipRect(child: child);
    }
    return ClipRRect(
      borderRadius: widget.borderRadius,
      child: child,
    );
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

    final scopeBox =
        handle!.scopeKey.currentContext?.findRenderObject() as RenderBox?;
    final cardBox = cardKey.currentContext?.findRenderObject() as RenderBox?;
    if (scopeBox != null &&
        cardBox != null &&
        scopeBox.hasSize &&
        !scopeBox.size.isEmpty) {
      final offsetInScope =
          cardBox.localToGlobal(Offset.zero, ancestor: scopeBox);
      final sw = scopeBox.size.width;
      final sh = scopeBox.size.height;
      u0 = (offsetInScope.dx / sw) * field.grid.uvScaleX;
      v0 = (offsetInScope.dy / sh) * field.grid.uvScaleY;
      uSpan = (size.width / sw) * field.grid.uvScaleX;
      vSpan = (size.height / sh) * field.grid.uvScaleY;
    } else {
      uSpan = field.grid.uvScaleX;
      vSpan = field.grid.uvScaleY;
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
