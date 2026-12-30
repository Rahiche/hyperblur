import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// All modes read the current full-size hardware-decoded frame.
enum HyperBlurVideoMode {
  /// Native drawing at source resolution, blurred across the whole image.
  full,

  /// Pass the filtered 1/8-size field to Flutter for final bilinear sampling.
  /// Both video dimensions must be multiples of eight.
  compact,

  /// Keep the video sharp outside a normalized, optionally rounded rectangle.
  panel,
}

/// How Android reads the hardware decoder. iOS always uses dense planes.
enum HyperBlurAndroidReduction {
  /// Average every input pixel through a half-width, half-height blur pass.
  dense,

  /// Gather the same samples in one pass. Often slower on mobile hardware.
  singlePass,

  /// Experimental. Reads one quarter of the source pixels. Regular patterns
  /// and high-contrast details can alias or shimmer.
  stratified,
}

/// A single silent local AVC background. The plugin owns the decoder and
/// Flutter texture. Only control messages and timing metadata cross to Dart.
///
/// Call [close] on teardown. Pause playback when the app is inactive. For
/// exact frame stepping use [nextFrame] instead of the constant-rate clock.
class HyperBlurVideoController {
  HyperBlurVideoController._(Map<Object?, Object?> info)
    : textureId = info['id'] as int,
      size = Size(
        (info['width'] as num).toDouble(),
        (info['height'] as num).toDouble(),
      ),
      textureSize = Size(
        (info['textureWidth'] as num).toDouble(),
        (info['textureHeight'] as num).toDouble(),
      ),
      duration = Duration(microseconds: (info['duration'] as int?) ?? 0),
      decoder = info['decoder'] as String,
      frameRate = (info['fps'] as num).toDouble();

  static const _channel = MethodChannel('org.hyperblur/video');

  /// Opens an upright, even-sized SDR H.264 file at its absolute [path].
  /// Supports Android 10+ and iOS 17+ when hardware decoding is available.
  /// [renderAhead] draws one unpublished output after each request and
  /// takes priority over [androidReadAhead]. It can improve request latency
  /// at the cost of one buffered frame and speculative work on pause.
  /// [androidReadAhead] lets the codec prepare one surface after replying.
  /// This moves work outside the next request and can consume a buffer
  /// even if playback stops. iOS ignores it.
  /// [sigma] and [cornerRadius] use source pixels. [panel] uses fractions of
  /// the width and height from the upper left. Widths are approximate.
  static Future<HyperBlurVideoController> openFile(
    String path, {
    double sigma = 48,
    bool androidReadAhead = false,
    bool renderAhead = false,
    HyperBlurVideoMode mode = HyperBlurVideoMode.full,
    HyperBlurAndroidReduction androidReduction =
        HyperBlurAndroidReduction.dense,
    Rect panel = const Rect.fromLTRB(.1, .1, .9, .9),
    double cornerRadius = 0,
  }) async {
    if (!path.startsWith('/')) {
      throw ArgumentError.value(
        path,
        'path',
        'Expected an absolute local file path',
      );
    }
    if (!sigma.isFinite || sigma < 16 || sigma > 96) {
      throw RangeError.range(sigma, 16, 96, 'sigma');
    }
    if (!panel.isFinite ||
        panel.isEmpty ||
        panel.left < 0 ||
        panel.top < 0 ||
        panel.right > 1 ||
        panel.bottom > 1) {
      throw ArgumentError.value(panel, 'panel');
    }
    if (!cornerRadius.isFinite || cornerRadius < 0) {
      throw ArgumentError.value(cornerRadius, 'cornerRadius');
    }
    final info = await _channel.invokeMapMethod<Object?, Object?>('open', {
      'path': path,
      'readAhead': androidReadAhead,
      'renderAhead': renderAhead,
      'mode': mode.name,
      'androidReduction': androidReduction.name,
      'taps': _weights(sigma),
      'rect': [panel.left, panel.top, panel.right, panel.bottom],
      'radius': cornerRadius,
    });
    if (info == null || info['hardware'] != true) {
      if (info?['id'] != null) {
        await _channel.invokeMethod<void>('close', {'id': info!['id']});
      }
      throw StateError('Hardware video decoding unavailable');
    }
    return HyperBlurVideoController._(info);
  }

  // Normalize the truncated Gaussian on the 8-pixel grid. One bilinear
  // sample represents the weighted sum of each adjacent pair on a side.
  static Float32List _weights(double sigma) {
    final scale = sigma / 8;
    final radius = (3 * scale).ceil();
    double weight(int k) =>
        k > radius ? 0 : math.exp(-.5 * k * k / (scale * scale));
    final taps = Float32List(38);
    var sum = 1.0;
    taps[1] = 1;
    for (int k = 1; k <= radius; k += 2) {
      final a = weight(k), b = weight(k + 1);
      taps[k + 1] = k + b / (a + b);
      taps[k + 2] = a + b;
      sum += 2 * (a + b);
    }
    for (int i = 1; i < taps.length; i += 2) {
      taps[i] /= sum;
    }
    return taps;
  }

  final int textureId;
  final Size size, textureSize;
  final String decoder;

  /// Track length, or zero if the container has no duration metadata.
  final Duration duration;
  final double frameRate;
  bool _closed = false, _pending = false, _playing = false;
  int _epoch = 0;
  Duration? _position;
  Duration _preparation = Duration.zero;

  /// Work scheduled after the previous request for the current frame.
  /// May overlap this request when the worker queue is busy.
  Duration get lastPreparation => _preparation;
  Duration? get position => _position;
  bool get isPlaying => _playing;

  Future<Duration?> _advance([Duration? target]) async {
    if (_closed || _pending) throw StateError('Closed or already decoding');
    _pending = true;
    try {
      final data = await _channel.invokeMapMethod<Object?, Object?>('next', {
        'id': textureId,
        if (target != null) 'seekUs': target.inMicroseconds,
      });
      _preparation = Duration(microseconds: data?['prepUs'] as int? ?? 0);
      if (data == null) return null;
      return _position = Duration(microseconds: data['pts'] as int);
    } finally {
      _pending = false;
    }
  }

  /// Advance the external texture once. Returns null at end of stream.
  Future<Duration?> nextFrame() {
    if (_playing) throw StateError('Pause before manual stepping');
    return _advance();
  }

  /// Display the closest frame at or after [target], clamped at the end.
  /// Only for short constant-rate clips starting at time zero. iOS may
  /// decode from the start to preserve dependencies across B-frames.
  Future<Duration?> seekFrame(Duration target) {
    if (_playing) throw StateError('Pause before seeking');
    if (duration <= Duration.zero) throw StateError('Unknown duration');
    final last = math.max(
      0,
      duration.inMicroseconds - (1000000 / frameRate).round(),
    );
    // Integer MP4 presentation times can differ by a microsecond.
    return _advance(
      Duration(
        microseconds: math.max(0, target.inMicroseconds.clamp(0, last) - 2),
      ),
    );
  }

  /// Restart at frame zero after the next advance.
  Future<void> rewind() async {
    if (_playing || _pending || _closed) {
      throw StateError('Pause before rewinding');
    }
    _pending = true;
    try {
      await _channel.invokeMethod<void>('rewind', {'id': textureId});
      _position = null;
    } finally {
      _pending = false;
    }
  }

  /// Runs until paused, closed or at end of stream. Wait for the returned
  /// future to complete before stepping manually. A slow device slows down
  /// playback instead of skipping input frames. No audio is played.
  Future<void> play({bool loop = false, double? fps}) async {
    final hz = fps ?? frameRate;
    if (!hz.isFinite || hz <= 0 || hz > 240) {
      throw ArgumentError.value(hz, 'fps');
    }
    if (_closed || _pending || _playing) {
      throw StateError('Closed or already playing');
    }
    final epoch = ++_epoch;
    _playing = true;
    final watch = Stopwatch()..start();
    var deadline = 0;
    final interval = (1000000 / hz).round();
    var empty = false;
    try {
      while (epoch == _epoch) {
        final time = await _advance();
        if (time == null) {
          if (!loop || empty || epoch != _epoch) break;
          await _channel.invokeMethod<void>('rewind', {'id': textureId});
          empty = true;
          continue;
        }
        empty = false;
        deadline = math.max(deadline + interval, watch.elapsedMicroseconds);
        final delay = deadline - watch.elapsedMicroseconds;
        if (delay > 0) {
          await Future<void>.delayed(Duration(microseconds: delay));
        }
      }
    } finally {
      if (epoch == _epoch) _playing = false;
    }
  }

  /// Stop after any in-flight frame. The current texture stays registered.
  void pause() {
    _playing = false;
    _epoch++;
  }

  /// Unregister the texture and release the native decoder.
  Future<void> close() async {
    if (_closed) return;
    pause();
    _closed = true;
    await _channel.invokeMethod<void>('close', {'id': textureId});
  }
}

/// Embed the live decoder texture inside a bounded Flutter layout.
/// Playback and disposal belong to the caller.
class HyperBlurVideo extends StatelessWidget {
  const HyperBlurVideo({
    super.key,
    required this.controller,
    this.fit = BoxFit.cover,
  });
  final HyperBlurVideoController controller;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: fit,
    clipBehavior: Clip.hardEdge,
    child: SizedBox.fromSize(
      size: controller.size,
      child: Texture(
        textureId: controller.textureId,
        filterQuality: FilterQuality.low,
      ),
    ),
  );
}
