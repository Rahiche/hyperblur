import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// All methods share the same source, output texture and edge policy.
enum MetalBlurMethod { hyperBlur, mps, coreImage }

/// A reusable Flutter texture backed by an Apple Metal blur plan.
///
/// Create once per still image, then change [render] parameters without sending
/// the image back across the channel. Await each frame before requesting another.
/// Release the native resources with [dispose] after removing the texture.
class HyperBlurMetalController {
  HyperBlurMetalController._(
    this.textureId,
    this.width,
    this.height,
    this.device,
    this._gpuMs,
  );

  static const _channel = MethodChannel('org.hyperblur/metal');
  static Future<String>? _initializing;
  static const _path = 'packages/hyperblur_metal/shaders';

  final int textureId;
  final int width;
  final int height;
  final String device;
  double _gpuMs;
  bool _disposed = false;

  /// GPU command-buffer duration for the last completed frame, including pan.
  double get gpuMilliseconds => _gpuMs;

  static Future<String> _initialize() async {
    try {
      final files = await Future.wait([
        rootBundle.loadString('$_path/HyperBlur.metal'),
        rootBundle.loadString('$_path/transfer.metal'),
      ]);
      return (await _channel.invokeMethod<String>('initialize', {
        'source': files.join('\n'),
      }))!;
    } catch (_) {
      _initializing = null;
      rethrow;
    }
  }

  static Map<String, Object> _parameters(
    double strength,
    Offset offset,
    MetalBlurMethod method,
  ) {
    if (!strength.isFinite || strength < 12 || strength > 80) {
      throw RangeError.range(strength, 12, 80, 'strength');
    }
    if (!offset.isFinite) throw ArgumentError.value(offset, 'offset');
    return {
      'strength': strength,
      'x': offset.dx,
      'y': offset.dy,
      'method': method.name,
    };
  }

  /// Supply tightly packed, premultiplied RGBA8 pixels.
  static Future<HyperBlurMetalController> fromRgba(
    Uint8List rgba, {
    required int width,
    required int height,
    double strength = 32,
    MetalBlurMethod method = MetalBlurMethod.hyperBlur,
  }) async {
    if (width < 1 ||
        height < 1 ||
        width > 16384 ||
        height > 16384 ||
        rgba.length != width * height * 4) {
      throw ArgumentError('Expected width × height × 4 RGBA8 bytes');
    }
    final params = _parameters(strength, Offset.zero, method);
    final device = await (_initializing ??= _initialize());
    final response = (await _channel.invokeMapMethod<String, Object>('create', {
      'width': width,
      'height': height,
      'rgba': rgba,
      ...params,
    }))!;
    return HyperBlurMetalController._(
      response['id'] as int,
      width,
      height,
      device,
      response['gpuMs'] as double,
    );
  }

  /// Upload a Flutter image once. The caller retains ownership of [image].
  static Future<HyperBlurMetalController> fromImage(
    ui.Image image, {
    double strength = 32,
    MetalBlurMethod method = MetalBlurMethod.hyperBlur,
  }) async {
    final w = image.width, h = image.height;
    final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (pixels == null) throw StateError('Image has no readable RGBA pixels');
    return fromRgba(
      Uint8List.sublistView(pixels),
      width: w,
      height: h,
      strength: strength,
      method: method,
    );
  }

  /// Decode and upload the first frame of a bundled image.
  static Future<HyperBlurMetalController> fromAsset(
    String asset, {
    double strength = 32,
    int? targetWidth,
    AssetBundle? bundle,
    MetalBlurMethod method = MetalBlurMethod.hyperBlur,
  }) async {
    final bytes = await (bundle ?? rootBundle).load(asset);
    final codec = await ui.instantiateImageCodec(
      Uint8List.sublistView(bytes),
      targetWidth: targetWidth,
    );
    try {
      final frame = await codec.getNextFrame();
      try {
        return await fromImage(frame.image, strength: strength, method: method);
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  void _checkAlive() {
    if (_disposed) throw StateError('Texture is disposed');
  }

  /// Change strength and sample offset in source pixels. Positive x samples
  /// further right. The future completes when the GPU result is published to
  /// Flutter's texture registry. The compositor still has to draw it.
  Future<double> render({
    required double strength,
    Offset offset = Offset.zero,
    MetalBlurMethod method = MetalBlurMethod.hyperBlur,
  }) async {
    _checkAlive();
    final time = await _channel.invokeMethod<double>('render', {
      'id': textureId,
      ..._parameters(strength, offset, method),
    });
    return _gpuMs = time!;
  }

  /// The full-resolution texture, scaled to fit the available bounds.
  Widget view({
    BoxFit fit = BoxFit.cover,
    Alignment alignment = Alignment.center,
  }) {
    _checkAlive();
    return ClipRect(
      child: FittedBox(
        fit: fit,
        alignment: alignment,
        child: SizedBox(
          width: width.toDouble(),
          height: height.toDouble(),
          child: Texture(
            textureId: textureId,
            filterQuality: FilterQuality.low,
          ),
        ),
      ),
    );
  }

  /// Explicit CPU readback for export or validation. Avoid this during playback.
  Future<Uint8List> readRgba() async {
    _checkAlive();
    return (await _channel.invokeMethod<Uint8List>('rgba', {'id': textureId}))!;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _channel.invokeMethod<void>('dispose', {'id': textureId});
  }
}

/// A native Metal blur of a still image. Strength changes reuse the upload.
/// Supply an [errorBuilder] for unsupported devices. For Flutter subtrees
/// use HyperBlurFilter instead.
class HyperBlurMetalImage extends StatefulWidget {
  const HyperBlurMetalImage.asset(
    this.asset, {
    super.key,
    this.strength = 32,
    this.fit = BoxFit.cover,
    this.targetWidth,
    this.errorBuilder,
    this.placeholder,
  });
  final String asset;
  final double strength;
  final BoxFit fit;
  final int? targetWidth;
  final Widget? placeholder;
  final Widget Function(BuildContext, Object)? errorBuilder;
  @override
  State<HyperBlurMetalImage> createState() => _MetalImageState();
}

class _MetalImageState extends State<HyperBlurMetalImage> {
  HyperBlurMetalController? _controller;
  AssetBundle? _bundle;
  Object? _error;
  int _revision = 0;
  bool _rendering = false;
  double? _applied;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bundle = DefaultAssetBundle.of(context);
    if (bundle != _bundle) {
      _bundle = bundle;
      _load();
    }
  }

  @override
  void didUpdateWidget(HyperBlurMetalImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.asset != oldWidget.asset ||
        widget.targetWidth != oldWidget.targetWidth) {
      _load();
    } else if (widget.strength != oldWidget.strength) {
      if (_error != null) {
        _load();
      } else {
        _update();
      }
    }
  }

  Future<void> _load() async {
    final revision = ++_revision;
    _error = null;
    final previous = _controller;
    _controller = null;
    unawaited(previous?.dispose());
    final strength = widget.strength;
    try {
      final controller = await HyperBlurMetalController.fromAsset(
        widget.asset,
        targetWidth: widget.targetWidth,
        strength: strength,
        bundle: _bundle,
      );
      if (!mounted || revision != _revision) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _applied = strength;
      });
      _update();
    } catch (error) {
      if (mounted && revision == _revision) setState(() => _error = error);
    }
  }

  // Coalesce a rapid slider gesture to the newest requested strength.
  Future<void> _update() async {
    if (_rendering || _controller == null) return;
    _rendering = true;
    try {
      while (mounted && _controller != null && widget.strength != _applied) {
        final current = _controller!;
        final strength = widget.strength;
        try {
          await current.render(strength: strength);
          if (current == _controller) _applied = strength;
        } catch (error) {
          if (mounted && current == _controller) {
            setState(() => _error = error);
            return;
          }
        }
      }
    } finally {
      _rendering = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (error != null) {
      return widget.errorBuilder?.call(context, error) ?? ErrorWidget(error);
    }
    return _controller?.view(fit: widget.fit) ??
        widget.placeholder ??
        const SizedBox.expand();
  }

  @override
  void dispose() {
    _revision++;
    unawaited(_controller?.dispose());
    super.dispose();
  }
}
