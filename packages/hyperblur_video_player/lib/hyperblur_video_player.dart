/// A video_player backend for silent hardware-decoded backgrounds.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:hyperblur/hyperblur.dart';
import 'package:video_player/video_player.dart' show VideoPlayerController;
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

export 'package:hyperblur/hyperblur.dart'
    show HyperBlurVideoMode, HyperBlurAndroidReduction;

/// Options for one local file. [onFrame] reports submitted video timestamps,
/// including paused previews and seeks. The second duration measures this
/// request and the third measures earlier preparation, which may overlap.
/// The callback does not signal display presentation.
class HyperBlurPlayback {
  const HyperBlurPlayback({
    this.mode = HyperBlurVideoMode.full,
    this.sigma = 48,
    this.panel = const Rect.fromLTRB(.1, .1, .9, .9),
    this.cornerRadius = 0,
    this.androidReduction = HyperBlurAndroidReduction.dense,
    this.androidReadAhead = false,
    this.renderAhead = false,
    this.onFrame,
  });

  final HyperBlurVideoMode mode;
  final double sigma, cornerRadius;
  final Rect panel;
  final HyperBlurAndroidReduction androidReduction;
  final bool androidReadAhead, renderAhead;
  final void Function(Duration pts, Duration elapsed, Duration preparation)?
  onFrame;
}

/// Install once after Flutter binding initialization and before creating
/// *any* video players. File selection is explicit and affects future opens.
/// Always dispose controllers, even following an initialization failure.
class HyperBlurVideoPlayers extends VideoPlayerPlatform {
  HyperBlurVideoPlayers._(this._stock);
  final VideoPlayerPlatform _stock;
  final _files = <String, HyperBlurPlayback>{};
  final _players = <int, _Playback>{};
  // Both endorsed mobile plugins use nonnegative IDs. -1 is reserved by
  // video_player. These are routing keys, never engine texture handles.
  int _next = -2;
  static HyperBlurVideoPlayers install() {
    final current = VideoPlayerPlatform.instance;
    if (current is HyperBlurVideoPlayers) return current;
    final backend = HyperBlurVideoPlayers._(current);
    VideoPlayerPlatform.instance = backend;
    return backend;
  }

  /// Select this exact file URI for silent texture playback. Open with
  /// VideoPlayerController.file as usual. Other files retain the stock path.
  void enable(
    File file, [
    HyperBlurPlayback options = const HyperBlurPlayback(),
  ]) {
    _files[Uri.file(file.absolute.path).toString()] = options;
  }

  /// Subsequent opens of the file use the stock backend.
  void disable(File file) =>
      _files.remove(Uri.file(file.absolute.path).toString());

  /// Select and construct a standard file controller. Call initialize()
  /// before using it. Selection persists until [disable].
  VideoPlayerController file(
    File file, [
    HyperBlurPlayback options = const HyperBlurPlayback(),
  ]) {
    enable(file, options);
    return VideoPlayerController.file(file);
  }

  @override
  Future<void> init() => _stock.init();

  @override
  Future<int?> create(DataSource dataSource) => createWithOptions(
    VideoCreationOptions(
      dataSource: dataSource,
      viewType: VideoViewType.textureView,
    ),
  );

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final src = options.dataSource;
    final optionsForFile =
        src.sourceType == DataSourceType.file &&
            options.viewType == VideoViewType.textureView
        ? _files[src.uri]
        : null;
    if (optionsForFile == null) return _stock.createWithOptions(options);
    final id = _next--;
    final player = _Playback(optionsForFile);
    _players[id] = player;
    // Publish failures through the stream so the stock controller completes
    // its creation future and can dispose even after an unsupported input.
    await player.open(Uri.parse(src.uri!).toFilePath());
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) =>
      _players[playerId]?.events.stream ?? _stock.videoEventsFor(playerId);

  @override
  Widget buildViewWithOptions(VideoViewOptions options) {
    final player = _players[options.playerId];
    if (player == null) return _stock.buildViewWithOptions(options);
    final source = player.source;
    return source == null
        ? const SizedBox.shrink()
        : Texture(
            textureId: source.textureId,
            filterQuality: FilterQuality.low,
          );
  }

  @override
  Widget buildView(int playerId) =>
      buildViewWithOptions(VideoViewOptions(playerId: playerId));
  @override
  Future<void> dispose(int playerId) async {
    final player = _players.remove(playerId);
    if (player != null) return player.dispose();
    if (playerId >= 0) await _stock.dispose(playerId);
  }

  @override
  Future<void> play(int playerId) =>
      _players[playerId]?.play() ?? _stock.play(playerId);
  @override
  Future<void> pause(int playerId) =>
      _players[playerId]?.pause() ?? _stock.pause(playerId);
  @override
  Future<void> seekTo(int playerId, Duration position) =>
      _players[playerId]?.seek(position) ?? _stock.seekTo(playerId, position);
  @override
  Future<Duration> getPosition(int playerId) async {
    final p = _players[playerId];
    if (p == null) return _stock.getPosition(playerId);
    return p.position;
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {
    final p = _players[playerId];
    if (p == null) return _stock.setLooping(playerId, looping);
    p.loop = looping;
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {
    final p = _players[playerId];
    if (p == null) return _stock.setPlaybackSpeed(playerId, speed);
    if (!speed.isFinite || speed <= 0) {
      throw ArgumentError.value(speed, 'speed');
    }
    p.speed = speed;
  }

  @override
  Future<void> setVolume(int playerId, double volume) async {
    if (!_players.containsKey(playerId)) {
      await _stock.setVolume(playerId, volume);
    }
  }

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) =>
      _stock.setMixWithOthers(mixWithOthers);
  @override
  Future<void> setAllowBackgroundPlayback(bool allowBackgroundPlayback) =>
      _stock.setAllowBackgroundPlayback(allowBackgroundPlayback);
  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(
    int playerId,
    bool preventsDisplaySleepDuringVideoPlayback,
  ) async {
    if (!_players.containsKey(playerId)) {
      await _stock.setPreventsDisplaySleepDuringVideoPlayback(
        playerId,
        preventsDisplaySleepDuringVideoPlayback,
      );
    }
  }

  @override
  Future<void> setWebOptions(int playerId, VideoPlayerWebOptions options) =>
      _stock.setWebOptions(playerId, options);
  @override
  bool isAudioTrackSupportAvailable() => _stock.isAudioTrackSupportAvailable();
  @override
  Future<List<VideoAudioTrack>> getAudioTracks(int playerId) async =>
      _players.containsKey(playerId)
      ? const []
      : _stock.getAudioTracks(playerId);
  @override
  Future<void> selectAudioTrack(int playerId, String trackId) async {
    if (_players.containsKey(playerId)) {
      throw UnsupportedError('Silent background');
    }
    await _stock.selectAudioTrack(playerId, trackId);
  }

  @override
  bool isVideoTrackSupportAvailable() => _stock.isVideoTrackSupportAvailable();
  @override
  Future<List<VideoTrack>> getVideoTracks(int playerId) async =>
      _players.containsKey(playerId)
      ? const []
      : _stock.getVideoTracks(playerId);
  @override
  Future<void> selectVideoTrack(int playerId, VideoTrack? track) async {
    if (!_players.containsKey(playerId)) {
      return _stock.selectVideoTrack(playerId, track);
    }
    if (track != null) throw UnsupportedError('Single AVC track');
  }
}

class _Playback {
  _Playback(this.options);
  final HyperBlurPlayback options;
  final events = StreamController<VideoEvent>();
  HyperBlurVideoController? source;
  Duration position = Duration.zero;
  double speed = 1;
  bool loop = false, playing = false, closed = false;
  Timer? timer;
  final clock = Stopwatch();
  int deadline = 0;
  Future<void> _pending = Future.value();

  void _fail(Object error) {
    playing = false;
    timer?.cancel();
    if (!closed) {
      events.addError(
        PlatformException(code: 'hyperblur_video', message: error.toString()),
      );
    }
  }

  Future<void> open(String path) async {
    try {
      final video = source = await HyperBlurVideoController.openFile(
        path,
        mode: options.mode,
        sigma: options.sigma,
        panel: options.panel,
        cornerRadius: options.cornerRadius,
        androidReduction: options.androidReduction,
        androidReadAhead: options.androidReadAhead,
        renderAhead: options.renderAhead,
      );
      if (video.duration <= Duration.zero ||
          video.frameRate <= 0 ||
          !video.frameRate.isFinite) {
        throw StateError(
          'A constant-rate clip with duration metadata is required',
        );
      }
      if (!await _frame()) throw StateError('Empty video');
      events.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: video.duration,
          size: video.size,
        ),
      );
    } catch (e) {
      _fail(e);
    }
  }

  Future<bool> _frame([Duration? target]) async {
    final watch = Stopwatch()..start();
    final pts = target == null
        ? await source!.nextFrame()
        : await source!.seekFrame(target);
    if (pts == null) return false;
    position = pts;
    if (!closed) {
      options.onFrame?.call(pts, watch.elapsed, source!.lastPreparation);
    }
    return true;
  }

  // Serialize timer, seek and teardown. Never put another decode request on
  // the platform channel while the previous texture is being updated.
  Future<void> _queue(Future<void> Function() run) {
    _pending = _pending
        .then((_) async {
          if (!closed) await run();
        })
        .catchError(_fail);
    return _pending;
  }

  void _schedule() {
    timer?.cancel();
    if (!playing || closed) return;
    final interval = math.max(1, (1e6 / (source!.frameRate * speed)).round());
    deadline = math.max(deadline + interval, clock.elapsedMicroseconds);
    timer = Timer(
      Duration(microseconds: deadline - clock.elapsedMicroseconds),
      () {
        unawaited(
          _queue(() async {
            if (!playing) return;
            if (!await _frame()) {
              if (!loop) {
                playing = false;
                position = source!.duration;
                if (!closed) {
                  events.add(VideoEvent(eventType: VideoEventType.completed));
                }
                return;
              }
              await source!.rewind();
              if (!await _frame()) throw StateError('Empty replay');
            }
            _schedule();
          }),
        );
      },
    );
  }

  Future<void> play() => _queue(() async {
    if (playing) return;
    playing = true;
    clock
      ..reset()
      ..start();
    deadline = 0;
    _schedule();
  });

  Future<void> pause() => _queue(() async {
    playing = false;
    timer?.cancel();
  });

  Future<void> seek(Duration target) => _queue(() async {
    timer?.cancel();
    if (target >= source!.duration && position == source!.duration) return;
    if (!await _frame(target)) throw StateError('Seek reached end of input');
    deadline = clock.elapsedMicroseconds;
    _schedule();
  });

  Future<void> dispose() async {
    closed = true;
    timer?.cancel();
    await _pending;
    await source?.close();
    unawaited(events.close());
  }
}
