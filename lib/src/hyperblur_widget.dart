import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'hyperblur_pipeline.dart';
import 'hyperblur_scope.dart';
import 'hyperblur_shaders.dart';
import 'hyperblur_tier.dart';

/// Outside a scope, applies a standalone [BackdropFilter]. The engine blur
/// handles wide radii by default. Inside [HyperBlurScope], positive radii
/// share the scope's sigma, color space and tier. Use [HyperBlurCard] to
/// express that shared behavior explicitly.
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
    this.linearLight = true,
    this.separable = false,
    this.allowStochasticSinglePass = false,
    this.dither = false,
    this.enabled = true,
    this.blendMode = BlendMode.srcOver,
  });

  /// The widget displayed above the blurred backdrop.
  final Widget child;

  /// Gaussian blur radius (`sigma`) in logical pixels.
  final double sigma;

  /// Sampling tier controlling speed vs. Gaussian tail precision.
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

  /// Request linear sRGB filtering on the standalone path.
  final bool linearLight;

  /// Uses a two-pass separable Gaussian approximation (`ImageFilter.compose`)
  /// when outside a [HyperBlurScope].
  final bool separable;

  /// Opt into stochastic sampling above six physical pixels outside a
  /// scope. Otherwise use the engine blur at these radii.
  final bool allowStochasticSinglePass;

  /// Enables subtle triangular IGN debanding on 8-bit displays.
  final bool dither;

  /// Disables the blur pass completely when `false`.
  final bool enabled;

  /// Blend mode passed to the underlying [BackdropFilter].
  final BlendMode blendMode;

  @override
  State<HyperBlur> createState() => _HyperBlurState();
}

class _HyperBlurState extends State<HyperBlur> {
  ui.FragmentProgram? _program;
  ui.FragmentShader? _shaderH;
  ui.FragmentShader? _shaderV;

  @override
  void initState() {
    super.initState();
    _program = HyperBlurShaders.bnrcProgram;
    if (_program != null) {
      _initShaders(_program!);
    } else {
      HyperBlurShaders.loadBnrc().then((program) {
        if (!mounted || program == null) return;
        setState(() {
          _program = program;
          _initShaders(program);
        });
      });
    }
  }

  void _initShaders(ui.FragmentProgram program) {
    _shaderH?.dispose();
    _shaderV?.dispose();
    _shaderH = program.fragmentShader();
    _shaderV = program.fragmentShader();
  }

  @override
  void dispose() {
    _shaderH?.dispose();
    _shaderV?.dispose();
    super.dispose();
  }

  bool _usesShader(double dpr) =>
      _shaderH != null &&
      _shaderV != null &&
      HyperBlurShaders.isShaderFilterSupported &&
      (widget.separable ||
          widget.allowStochasticSinglePass ||
          widget.sigma * dpr <= 6.0);

  ui.ImageFilter _buildFilter(double devicePixelRatio) {
    final sigma = widget.sigma.clamp(0.0, 256.0);
    final sh = _shaderH;
    final sv = _shaderV;

    if (sh != null && sv != null && _usesShader(devicePixelRatio)) {
      final tierVal = switch (widget.tier) {
        HyperBlurTier.fast => 1.0,
        HyperBlurTier.temporal => 1.5,
        HyperBlurTier.balanced => 2.0,
        HyperBlurTier.exact => 3.0,
      };
      final physicalSigma = sigma * devicePixelRatio;
      final tintAlpha = (widget.tintStrength * widget.tintColor.a).clamp(
        0.0,
        1.0,
      );

      if (widget.separable) {
        // Pass 1 (Horizontal): optional linear-light decode, no grading yet
        sh.setFloat(2, physicalSigma);
        sh.setFloat(3, tierVal);
        sh.setFloat(4, 1.0); // dirX
        sh.setFloat(5, 0.0); // dirY
        sh.setFloat(6, 0.0);
        sh.setFloat(7, 0.0);
        sh.setFloat(8, 0.0);
        sh.setFloat(9, 0.0);
        sh.setFloat(10, 0.0);
        sh.setFloat(11, 0.0);
        sh.setFloat(12, widget.linearLight ? 1.0 : 0.0); // decode linear
        sh.setFloat(13, -1.0); // intermediate pass

        // Pass 2 (Vertical): linear-light encode + tint + specular + IGN dither
        sv.setFloat(2, physicalSigma);
        sv.setFloat(3, tierVal);
        sv.setFloat(4, 0.0); // dirX
        sv.setFloat(5, 1.0); // dirY
        sv.setFloat(6, widget.tintColor.r);
        sv.setFloat(7, widget.tintColor.g);
        sv.setFloat(8, widget.tintColor.b);
        sv.setFloat(9, tintAlpha);
        sv.setFloat(10, widget.specularStrength.clamp(0.0, 1.0));
        sv.setFloat(11, widget.saturationBoost.clamp(-1.0, 1.0));
        sv.setFloat(12, widget.linearLight ? 2.0 : 0.0); // encode sRGB
        sv.setFloat(13, widget.dither ? 1.0 : 0.0); // final pass

        return ui.ImageFilter.compose(
          outer: ui.ImageFilter.shader(sv),
          inner: ui.ImageFilter.shader(sh),
        );
      }

      // Small radii use deterministic samples.
      // Large radii outside HyperBlurScope: use ImageFilter.blur
      // unless allowStochasticSinglePass is explicitly opted into.
      if (physicalSigma <= 6.0 || widget.allowStochasticSinglePass) {
        sh.setFloat(2, physicalSigma);
        sh.setFloat(3, tierVal);
        sh.setFloat(4, 0.0);
        sh.setFloat(5, 0.0);
        sh.setFloat(6, widget.tintColor.r);
        sh.setFloat(7, widget.tintColor.g);
        sh.setFloat(8, widget.tintColor.b);
        sh.setFloat(9, tintAlpha);
        sh.setFloat(10, widget.specularStrength.clamp(0.0, 1.0));
        sh.setFloat(11, widget.saturationBoost.clamp(-1.0, 1.0));
        sh.setFloat(12, widget.linearLight ? 3.0 : 0.0); // decode + encode
        sh.setFloat(13, widget.dither ? 1.0 : 0.0);

        return ui.ImageFilter.shader(sh);
      }
    }

    ui.ImageFilter filter = ui.ImageFilter.blur(
      sigmaX: sigma,
      sigmaY: sigma,
      tileMode: TileMode.clamp,
    );
    if (widget.linearLight) {
      filter = ui.ImageFilter.compose(
        outer: const ui.ColorFilter.linearToSrgbGamma(),
        inner: ui.ImageFilter.compose(
          outer: filter,
          inner: const ui.ColorFilter.srgbToLinearGamma(),
        ),
      );
    }
    final boost = widget.saturationBoost.clamp(-1.0, 1.0);
    if (boost != 0) {
      final r = -boost * 0.2126, g = -boost * 0.7152, b = -boost * 0.0722;
      final k = 1 + boost;
      filter = ui.ImageFilter.compose(
        inner: filter,
        outer: ui.ColorFilter.matrix([
          k + r,
          g,
          b,
          0,
          0,
          r,
          k + g,
          b,
          0,
          0,
          r,
          g,
          k + b,
          0,
          0,
          0,
          0,
          0,
          1,
          0,
        ]),
      );
    }
    return filter;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || widget.sigma <= 0.0) {
      return widget.child;
    }

    // The ancestor owns the blur settings for all cards.
    if (HyperBlurScope.hasScope(context)) {
      return HyperBlurCard(
        borderRadius: widget.borderRadius,
        tintColor: widget.tintColor,
        tintStrength: widget.tintStrength,
        specularStrength: widget.specularStrength,
        saturationBoost: widget.saturationBoost,
        borderWidth: 0.0,
        padding: EdgeInsets.zero,
        dither: widget.dither,
        child: widget.child,
      );
    }

    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final usesFallbackBlur = !_usesShader(dpr);
    final tintAlpha = (widget.tintStrength * widget.tintColor.a).clamp(
      0.0,
      1.0,
    );

    Widget content = widget.child;
    if (usesFallbackBlur &&
        (tintAlpha > 0.001 || widget.specularStrength > 0.001)) {
      content = DecoratedBox(
        decoration: BoxDecoration(
          color: tintAlpha > 0.001
              ? widget.tintColor.withValues(alpha: tintAlpha)
              : null,
          gradient: widget.specularStrength > 0.001
              ? LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(
                      alpha: (widget.specularStrength * 0.14).clamp(0.0, 0.25),
                    ),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 0.35],
                )
              : null,
        ),
        child: content,
      );
    }

    final filtered = BackdropFilter(
      filter: _buildFilter(dpr),
      blendMode: widget.blendMode,
      child: content,
    );

    if (widget.borderRadius == BorderRadius.zero) {
      return ClipRect(child: filtered);
    }
    return ClipRRect(borderRadius: widget.borderRadius, child: filtered);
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
    this.linearLight = true,
    this.dither = false,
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

  /// Enables linear-light energy-preserving blur.
  final bool linearLight;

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
      linearLight: linearLight,
      dither: dither,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          border: borderWidth > 0
              ? Border.all(color: borderColor, width: borderWidth)
              : null,
        ),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// Reconstructs a full-resolution `C²`-smooth blurred surface directly from a
/// coarse [ui.Image] using a 16-sample cubic B-spline
/// shader with exact `ceil(H/S)` UV registration.
///
/// Reuses a single cached [ui.FragmentShader] instance across frames to avoid
/// per-frame native handle allocation churn.
class HyperBlurImage extends StatefulWidget {
  /// Creates a cubic B-spline viewer for [coarseImage].
  const HyperBlurImage({
    super.key,
    required this.coarseImage,
    this.uvScale = const Offset(1.0, 1.0),
    this.uvOrigin = Offset.zero,
    this.cachedCubic = false,
    this.tintColor = Colors.transparent,
    this.tintStrength = 0.0,
    this.specularStrength = 0.0,
    this.saturationBoost = 0.0,
    this.linearLight = false,
    this.dither = false,
    this.child,
  });

  /// Displays the interior of a field, including its physical UV correction
  /// and linear-light encoding. Keep the field alive while it is displayed.
  factory HyperBlurImage.fromField(
    HyperBlurCoarseField field, {
    Key? key,
    Widget? child,
  }) {
    final w = field.image.width, h = field.image.height;
    return HyperBlurImage(
      key: key,
      coarseImage: field.image,
      cachedCubic: field.subdivisions > 1,
      uvOrigin: Offset(field.textureOrigin / w, field.textureOrigin / h),
      uvScale: Offset(
        field.grid.uvScaleX * field.grid.width * field.subdivisions / w,
        field.grid.uvScaleY * field.grid.height * field.subdivisions / h,
      ),
      linearLight: field.linearLight,
      child: child,
    );
  }

  /// Display a precomputed cubic field using bilinear interpolation.
  final bool cachedCubic;

  /// Normalized texture coordinate at the top left of the visible region.
  final Offset uvOrigin;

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

  /// Optional vibrancy boost in `[-1.0, 1.0]`.
  final double saturationBoost;

  /// Set `true` if [coarseImage] stores linear-light RGB values.
  final bool linearLight;

  /// Enables triangular IGN debanding.
  final bool dither;

  /// Optional child overlaid on top of the reconstructed surface.
  final Widget? child;

  @override
  State<HyperBlurImage> createState() => _HyperBlurImageState();
}

class _HyperBlurImageState extends State<HyperBlurImage> {
  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    final program = HyperBlurShaders.reconstructProgram;
    if (program != null) {
      _shader = program.fragmentShader();
    } else {
      HyperBlurShaders.loadReconstruct().then((p) {
        if (!mounted || p == null) return;
        setState(() => _shader = p.fragmentShader());
      });
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _HyperBlurImagePainter(
        shader: _shader,
        coarseImage: widget.coarseImage,
        cachedCubic: widget.cachedCubic,
        uvScale: widget.uvScale,
        uvOrigin: widget.uvOrigin,
        tintColor: widget.tintColor,
        tintStrength: widget.tintStrength,
        specularStrength: widget.specularStrength,
        saturationBoost: widget.saturationBoost,
        linearLight: widget.linearLight,
        dither: widget.dither,
      ),
      child: widget.child,
    );
  }
}

class _HyperBlurImagePainter extends CustomPainter {
  const _HyperBlurImagePainter({
    required this.shader,
    required this.coarseImage,
    required this.cachedCubic,
    required this.uvScale,
    required this.uvOrigin,
    required this.tintColor,
    required this.tintStrength,
    required this.specularStrength,
    required this.saturationBoost,
    required this.linearLight,
    required this.dither,
  });

  final ui.FragmentShader? shader;
  final bool cachedCubic;
  final ui.Image coarseImage;
  final Offset uvScale;
  final Offset uvOrigin;
  final Color tintColor;
  final double tintStrength;
  final double specularStrength;
  final double saturationBoost;
  final bool linearLight;
  final bool dither;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final s = shader;
    if (s == null) {
      final width = coarseImage.width, height = coarseImage.height;
      canvas.drawImageRect(
        coarseImage,
        Rect.fromLTWH(
          uvOrigin.dx * width,
          uvOrigin.dy * height,
          uvScale.dx * width,
          uvScale.dy * height,
        ),
        Offset.zero & size,
        Paint()
          ..filterQuality = FilterQuality.high
          ..colorFilter = linearLight
              ? const ui.ColorFilter.linearToSrgbGamma()
              : null,
      );
      return;
    }

    s.setFloat(0, size.width);
    s.setFloat(1, size.height);
    s.setFloat(2, coarseImage.width.toDouble());
    s.setFloat(3, coarseImage.height.toDouble());
    s.setFloat(4, uvOrigin.dx);
    s.setFloat(5, uvOrigin.dy);
    s.setFloat(6, uvScale.dx);
    s.setFloat(7, uvScale.dy);

    final alpha = (tintStrength * tintColor.a).clamp(0.0, 1.0);
    s.setFloat(8, tintColor.r);
    s.setFloat(9, tintColor.g);
    s.setFloat(10, tintColor.b);
    s.setFloat(11, alpha);

    s.setFloat(12, specularStrength.clamp(0.0, 1.0));
    s.setFloat(13, saturationBoost.clamp(-1.0, 1.0));
    s.setFloat(14, linearLight ? 1.0 : 0.0);
    s.setFloat(15, dither ? 1.0 : 0.0);

    s.setFloat(16, 0);
    s.setFloat(17, 0);
    s.setFloat(18, cachedCubic ? 1 : 0);
    s.setImageSampler(0, coarseImage);

    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = s
        ..filterQuality = FilterQuality.low,
    );
  }

  @override
  bool shouldRepaint(covariant _HyperBlurImagePainter oldDelegate) {
    return oldDelegate.shader != shader ||
        oldDelegate.coarseImage != coarseImage ||
        oldDelegate.cachedCubic != cachedCubic ||
        oldDelegate.uvScale != uvScale ||
        oldDelegate.uvOrigin != uvOrigin ||
        oldDelegate.tintColor != tintColor ||
        oldDelegate.tintStrength != tintStrength ||
        oldDelegate.specularStrength != specularStrength ||
        oldDelegate.saturationBoost != saturationBoost ||
        oldDelegate.linearLight != linearLight ||
        oldDelegate.dither != dither;
  }
}
