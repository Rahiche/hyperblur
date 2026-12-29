import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'hyperblur_shaders.dart';
import 'hyperblur_tier.dart';

/// A drop-in real-time backdrop blur widget powered by HyperBlur's Blue-Noise
/// Rotated Centrosymmetric (`BN-RC`) GPU shader.
///
/// Automatically falls back to Flutter's built-in [ui.ImageFilter.blur] while
/// shaders are warming up or on renderers where `ImageFilter.shader` is
/// unavailable.
class HyperBlur extends StatefulWidget {
  /// Creates a [HyperBlur] backdrop widget.
  const HyperBlur({
    super.key,
    required this.child,
    this.sigma = 24.0,
    this.tier = HyperBlurTier.balanced,
    this.borderRadius = BorderRadius.zero,
    this.tintColor = Colors.transparent,
    this.tintStrength = 0.0,
    this.specularStrength = 0.0,
    this.saturationBoost = 0.0,
    this.dither = true,
    this.enabled = true,
    this.blendMode = BlendMode.srcOver,
  });

  /// The widget displayed above the blurred backdrop.
  final Widget child;

  /// Gaussian blur radius (`sigma`) in logical pixels.
  final double sigma;

  /// Sampling tier controlling speed vs. single-frame quality.
  final HyperBlurTier tier;

  /// Clip radius applied around the blurred backdrop.
  final BorderRadiusGeometry borderRadius;

  /// Optional frosted tint blended over the blurred surface.
  final Color tintColor;

  /// Strength of [tintColor] in `[0.0, 1.0]`.
  final double tintStrength;

  /// Optional top-edge specular sheen strength in `[0.0, 1.0]`.
  final double specularStrength;

  /// Optional vibrancy boost in `[-1.0, 1.0]` for glass surfaces.
  final double saturationBoost;

  /// Enables Interleaved Gradient Noise (IGN) debanding on 8-bit displays.
  final bool dither;

  /// Disables the blur pass completely when `false`.
  final bool enabled;

  /// Blend mode passed to the underlying [BackdropFilter].
  final BlendMode blendMode;

  @override
  State<HyperBlur> createState() => _HyperBlurState();
}

class _HyperBlurState extends State<HyperBlur>
    with SingleTickerProviderStateMixin {
  ui.FragmentProgram? _program;
  ui.FragmentShader? _shader;
  Ticker? _ticker;
  int _frameIndex = 0;

  @override
  void initState() {
    super.initState();
    _program = HyperBlurShaders.bnrcProgram;
    if (_program != null) {
      _shader = _program!.fragmentShader();
    } else {
      HyperBlurShaders.loadBnrc().then((program) {
        if (!mounted || program == null) return;
        setState(() {
          _program = program;
          _shader = program.fragmentShader();
        });
      });
    }
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant HyperBlur oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tier != widget.tier || oldWidget.enabled != widget.enabled) {
      _syncTicker();
    }
  }

  void _syncTicker() {
    final shouldTick = widget.enabled && widget.tier == HyperBlurTier.temporal;
    if (shouldTick && _ticker == null) {
      _ticker = createTicker((_) {
        setState(() {
          _frameIndex = (_frameIndex + 1) & 0xFFFF;
        });
      })..start();
    } else if (!shouldTick && _ticker != null) {
      _ticker!.dispose();
      _ticker = null;
    }
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _shader?.dispose();
    super.dispose();
  }

  ui.ImageFilter _buildFilter(double devicePixelRatio) {
    final sigma = widget.sigma.clamp(0.0, 256.0);
    final shader = _shader;
    if (shader != null && HyperBlurShaders.isShaderFilterSupported) {
      final rings = switch (widget.tier) {
        HyperBlurTier.fast => 1.0,
        HyperBlurTier.temporal => 1.0,
        HyperBlurTier.balanced => 2.0,
        HyperBlurTier.exact => 3.0,
      };
      final phase = widget.tier == HyperBlurTier.temporal
          ? HyperBlurMath.temporalPhase(_frameIndex)
          : 0.0;

      // Slots 0, 1 are reserved for u_size (injected by ImageFilter.shader).
      shader.setFloat(2, sigma * devicePixelRatio);
      shader.setFloat(3, rings);
      shader.setFloat(4, phase);
      shader.setFloat(5, widget.dither ? 1.0 : 0.0);

      final tintAlpha =
          (widget.tintStrength * widget.tintColor.a).clamp(0.0, 1.0);
      shader.setFloat(6, widget.tintColor.r);
      shader.setFloat(7, widget.tintColor.g);
      shader.setFloat(8, widget.tintColor.b);
      shader.setFloat(9, tintAlpha);

      shader.setFloat(10, widget.specularStrength.clamp(0.0, 1.0));
      shader.setFloat(11, widget.saturationBoost.clamp(-1.0, 1.0));
      shader.setFloat(12, 0.0);
      shader.setFloat(13, 0.0);

      return ui.ImageFilter.shader(shader);
    }

    return ui.ImageFilter.blur(
      sigmaX: sigma,
      sigmaY: sigma,
      tileMode: TileMode.clamp,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || widget.sigma <= 0.0) {
      return widget.child;
    }

    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final filtered = BackdropFilter(
      filter: _buildFilter(dpr),
      blendMode: widget.blendMode,
      child: widget.child,
    );

    if (widget.borderRadius == BorderRadius.zero) {
      return ClipRect(child: filtered);
    }
    return ClipRRect(
      borderRadius: widget.borderRadius,
      child: filtered,
    );
  }
}

/// A ready-to-use Liquid Glass frosted panel powered by [HyperBlur].
class HyperBlurGlass extends StatelessWidget {
  /// Creates a frosted glass card with rounded corners, subtle border, and
  /// configurable blur radius.
  const HyperBlurGlass({
    super.key,
    required this.child,
    this.sigma = 28.0,
    this.tier = HyperBlurTier.balanced,
    this.borderRadius = const BorderRadius.all(Radius.circular(24)),
    this.tintColor = const Color(0xFFEAF4FF),
    this.tintStrength = 0.14,
    this.specularStrength = 0.75,
    this.saturationBoost = 0.18,
    this.borderColor = const Color(0x55FFFFFF),
    this.borderWidth = 1.0,
    this.padding = const EdgeInsets.all(20),
    this.dither = true,
  });

  /// Content rendered inside the glass panel.
  final Widget child;

  /// Gaussian blur radius in logical pixels.
  final double sigma;

  /// Sampling tier for the backdrop blur.
  final HyperBlurTier tier;

  /// Corner radius of the glass panel.
  final BorderRadiusGeometry borderRadius;

  /// Frosted tint color mixed into the blurred backdrop.
  final Color tintColor;

  /// Tint blend strength in `[0.0, 1.0]`.
  final double tintStrength;

  /// Top-edge specular sheen strength in `[0.0, 1.0]`.
  final double specularStrength;

  /// Color vibrancy boost behind the glass in `[-1.0, 1.0]`.
  final double saturationBoost;

  /// Hairline glass edge highlight color.
  final Color borderColor;

  /// Hairline border width.
  final double borderWidth;

  /// Inner padding around [child].
  final EdgeInsetsGeometry padding;

  /// Enables IGN debanding on 8-bit displays.
  final bool dither;

  @override
  Widget build(BuildContext context) {
    return HyperBlur(
      sigma: sigma,
      tier: tier,
      borderRadius: borderRadius,
      tintColor: tintColor,
      tintStrength: tintStrength,
      specularStrength: specularStrength,
      saturationBoost: saturationBoost,
      dither: dither,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          border: borderWidth > 0
              ? Border.all(color: borderColor, width: borderWidth)
              : null,
        ),
        child: Padding(
          padding: padding,
          child: child,
        ),
      ),
    );
  }
}

/// Reconstructs a full-resolution `C²`-smooth blurred surface directly from a
/// tiny coarse [ui.Image] using Sigg & Hadwiger's 4-tap hardware Cubic B-Spline
/// shader with exact `ceil(H/S)` UV registration.
///
/// Ideal when sharing one tiny L2-resident coarse blurred backdrop across many
/// translucent cards or panels with zero full-resolution copy overhead.
class HyperBlurImage extends StatefulWidget {
  /// Creates a zero-copy 4-tap Cubic B-Spline viewer for [coarseImage].
  const HyperBlurImage({
    super.key,
    required this.coarseImage,
    this.uvScale = const Offset(1.0, 1.0),
    this.tintColor = Colors.transparent,
    this.tintStrength = 0.0,
    this.specularStrength = 0.0,
    this.child,
  });

  /// Pre-filtered coarse backdrop texture (e.g. `120×68` for 4K at `sigma=64`).
  final ui.Image coarseImage;

  /// Exact physical UV registration scale from [HyperBlurMath.coarseGrid].
  final Offset uvScale;

  /// Optional glass tint color.
  final Color tintColor;

  /// Strength of [tintColor] in `[0.0, 1.0]`.
  final double tintStrength;

  /// Optional top-edge specular sheen strength in `[0.0, 1.0]`.
  final double specularStrength;

  /// Optional child overlaid on top of the reconstructed surface.
  final Widget? child;

  @override
  State<HyperBlurImage> createState() => _HyperBlurImageState();
}

class _HyperBlurImageState extends State<HyperBlurImage> {
  ui.FragmentProgram? _program;

  @override
  void initState() {
    super.initState();
    _program = HyperBlurShaders.reconstructProgram;
    if (_program == null) {
      HyperBlurShaders.loadReconstruct().then((program) {
        if (!mounted || program == null) return;
        setState(() => _program = program);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _HyperBlurImagePainter(
        program: _program,
        coarseImage: widget.coarseImage,
        uvScale: widget.uvScale,
        tintColor: widget.tintColor,
        tintStrength: widget.tintStrength,
        specularStrength: widget.specularStrength,
      ),
      child: widget.child,
    );
  }
}

class _HyperBlurImagePainter extends CustomPainter {
  const _HyperBlurImagePainter({
    required this.program,
    required this.coarseImage,
    required this.uvScale,
    required this.tintColor,
    required this.tintStrength,
    required this.specularStrength,
  });

  final ui.FragmentProgram? program;
  final ui.Image coarseImage;
  final Offset uvScale;
  final Color tintColor;
  final double tintStrength;
  final double specularStrength;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final p = program;
    if (p == null) {
      paintImage(
        canvas: canvas,
        rect: Offset.zero & size,
        image: coarseImage,
        fit: BoxFit.fill,
        filterQuality: FilterQuality.high,
      );
      return;
    }

    final shader = p.fragmentShader();
    try {
      shader.setFloat(0, size.width);
      shader.setFloat(1, size.height);
      shader.setFloat(2, coarseImage.width.toDouble());
      shader.setFloat(3, coarseImage.height.toDouble());
      shader.setFloat(4, uvScale.dx);
      shader.setFloat(5, uvScale.dy);

      final alpha = (tintStrength * tintColor.a).clamp(0.0, 1.0);
      shader.setFloat(6, tintColor.r);
      shader.setFloat(7, tintColor.g);
      shader.setFloat(8, tintColor.b);
      shader.setFloat(9, alpha);

      shader.setFloat(10, specularStrength.clamp(0.0, 1.0));
      shader.setFloat(11, 0.0);
      shader.setFloat(12, 0.0);
      shader.setFloat(13, 0.0);

      shader.setImageSampler(0, coarseImage);

      final paint = Paint()..shader = shader;
      canvas.drawRect(Offset.zero & size, paint);
    } finally {
      shader.dispose();
    }
  }

  @override
  bool shouldRepaint(covariant _HyperBlurImagePainter oldDelegate) {
    return oldDelegate.program != program ||
        oldDelegate.coarseImage != coarseImage ||
        oldDelegate.uvScale != uvScale ||
        oldDelegate.tintColor != tintColor ||
        oldDelegate.tintStrength != tintStrength ||
        oldDelegate.specularStrength != specularStrength;
  }
}
