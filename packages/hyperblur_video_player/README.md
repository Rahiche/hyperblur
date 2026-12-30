# HyperBlur for Flutter video_player

Use the standard `VideoPlayerController.file` and `VideoPlayer` widget to display a **silent local video background**. The optional backend lets one hardware decoder feed the GPU blur and one Flutter texture. No fork, CPU frame readback, second player or full-resolution RGB conversion texture is required.

This is an experimental local package. Use the [regular video player](https://pub.dev/packages/video_player) for audio, streaming, DRM, variable frame rates and other unsupported sources. Files selected here are silent even when they contain audio. See [device measurements](https://rahiche.github.io/hyperblur/benchmarks.html#playback).

## Try the example

Run `./packages/hyperblur_video_player/example/run.sh -d DEVICE_ID` from the repository root with a physical Android or iOS device. To configure iPhone signing first, pass `--prepare` and open the generated Runner workspace in Xcode. The [example](example/main.dart) switches the same file between the platform player and two filtered routes. Switching recreates the controller.

## Install

Keep the repository intact and point the app at this subdirectory. It references the root HyperBlur package through a relative dependency. The standard image blur package does not depend on video_player. Rebuild the native app after changing plugins.

```yaml
dependencies:
  video_player: ^2.11.1
  hyperblur_video_player:
    path: ../hyperblur/packages/hyperblur_video_player
```

Use Flutter 3.38 or later with compatible dependencies. The device study used Flutter 3.47.5 and video_player 2.14.1.

```dart
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:hyperblur_video_player/hyperblur_video_player.dart';
import 'package:video_player/video_player.dart';

late final HyperBlurVideoPlayers players;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  players = HyperBlurVideoPlayers.install();
  runApp(const MyApp());
}

Future<VideoPlayerController> openBackground(File clip) async {
  players.enable(clip, const HyperBlurPlayback(
    mode: HyperBlurVideoMode.panel,
    panel: Rect.fromLTRB(.08, .14, .72, .62),
    cornerRadius: 68,
    sigma: 48,
    renderAhead: true,
  ));
  final video = VideoPlayerController.file(clip);
  try {
    await video.initialize();
    await video.setLooping(true);
    await video.play();
    return video;
  } catch (_) {
    await video.dispose();
    rethrow;
  }
}

Widget background(VideoPlayerController video) => AspectRatio(
  aspectRatio: video.value.aspectRatio,
  child: VideoPlayer(video),
);
```

Install once **before initializing any player**, since video_player initializes the platform implementation when it changes. Selection applies to future texture controllers with the same absolute file URI. Call `players.disable(clip)` to restore stock routing for future opens. Dispose the controller when the widget is removed. Existing controllers keep their original route. Network, asset and unselected file sources pass through to the registered platform implementation. A device that cannot hardware-decode a selected file reports an error. There is no automatic software fallback.

## What the settings change

* `mode` selects full-resolution blur, a fixed glass panel, or compact full blur enlarged by Flutter. [Input constraints and filter options](../../doc/USAGE.md#hardware-decoded-video) also apply here.
* `renderAhead: true` decodes and filters one future frame into its final output buffer. Android defers the EGL surface swap. iOS defers handing the retained Metal output to the texture callback. This trades an extra outstanding buffer and potentially wasted work on pause or seek for a shorter request. The next frame stays hidden until requested. The default renders on demand.
* `androidReadAhead: true` prepares only the next decoder frame. The render-ahead setting takes priority. iOS ignores the Android settings.
* `onFrame` optionally reports the submitted timestamp, elapsed request time and prior preparation time. These are metadata. Timers can overlap and the callback does not measure display presentation.

For short upright, constant-rate SDR H.264 files starting at zero, the backend supports play, pause, seek, loop, playback rate and position. The clock uses the track's reported rate, and slows if decoding cannot keep up. iOS seeks decode dependencies from the beginning and can take time on long clips. Android seeks from a previous sync sample. The filtered route has no audio, track selection, or native display wake lock. Playback uses the standard controller lifecycle.

## Why selection happens before opening

Flutter's [video player platform interface](https://pub.dev/documentation/video_player_platform_interface/latest/video_player_platform_interface/VideoPlayerPlatform-class.html) lets a backend implement creation, playback events and view construction. An existing player's texture number alone gives this package no decoder surface. The adapter uses the HyperBlur MediaCodec or VideoToolbox backend for selected files in place of the stock native player, with the same public Dart controller and widget. To change a running player, reopen it and restore position. Decoder internals, driver conversions and Flutter composition are outside the package's control.
