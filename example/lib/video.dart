// Run with ./example/run_video.sh on a physical Android or iOS device.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hyperblur/hyperblur.dart';

void main() => runApp(
  MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(useMaterial3: true),
    home: const VideoExample(),
  ),
);

class VideoExample extends StatefulWidget {
  const VideoExample({super.key});
  @override
  State<VideoExample> createState() => _VideoState();
}

class _VideoState extends State<VideoExample> with WidgetsBindingObserver {
  HyperBlurVideoController? player;
  HyperBlurVideoMode mode = HyperBlurVideoMode.panel;
  late final Future<File> file;
  Future<void>? playback;
  String? message;
  bool active = true, paused = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    file = prepare();
    unawaited(select(mode));
  }

  // Only the compressed asset is written, once. No decoded pixels enter Dart.
  Future<File> prepare() async {
    final bytes = await rootBundle.load('reel.mp4');
    final dir = await Directory.systemTemp.createTemp('hb_video_');
    return File('${dir.path}/reel.mp4').writeAsBytes(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    );
  }

  Future<void> select(HyperBlurVideoMode next) async {
    final old = player;
    setState(() {
      mode = next;
      player = null;
      message = null;
    });
    try {
      await old?.close();
      final source = await file;
      if (!mounted) return;
      final controller = await HyperBlurVideoController.openFile(
        source.path,
        mode: mode,
        cornerRadius: 68,
        panel: const Rect.fromLTRB(.08, .14, .72, .62),
      );
      if (!mounted) {
        await controller.close();
        return;
      }
      setState(() {
        player = controller;
        paused = false;
      });
      resume();
    } catch (e) {
      if (mounted) setState(() => message = e.toString());
    }
  }

  void resume() {
    final current = player;
    if (current == null || paused || !active || playback != null || !mounted) {
      return;
    }
    playback = current
        .play(loop: true, fps: 30)
        .catchError((Object e) {
          if (mounted && current == player) {
            setState(() {
              message = e.toString();
              paused = true;
            });
          }
        })
        .whenComplete(() {
          playback = null;
          if (mounted && !paused && active) resume();
        });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    active = state == AppLifecycleState.resumed;
    if (active) {
      resume();
    } else {
      player?.pause();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final old = player;
    player = null;
    unawaited(release(old));
    super.dispose();
  }

  Future<void> release(HyperBlurVideoController? old) async {
    await old?.close();
    try {
      final source = await file;
      await source.parent.delete(recursive: true);
    } on FileSystemException {
      // The OS can evict temporary assets before the app closes.
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xff08121b),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: message != null
                  ? Text(message!)
                  : player == null
                  ? const CircularProgressIndicator()
                  : AspectRatio(
                      aspectRatio: player!.size.aspectRatio,
                      child: HyperBlurVideo(
                        controller: player!,
                        fit: BoxFit.fill,
                      ),
                    ),
            ),
          ),
          if (player != null)
            Text(
              '${player!.decoder}  ·  ${player!.textureSize.width.toInt()} × ${player!.textureSize.height.toInt()}',
            ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final item in HyperBlurVideoMode.values)
                  ChoiceChip(
                    label: Text(item.name),
                    selected: mode == item,
                    onSelected: player == null
                        ? null
                        : (selected) {
                            if (selected) unawaited(select(item));
                          },
                  ),
                IconButton(
                  tooltip: paused ? 'Play' : 'Pause',
                  icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                  onPressed: player == null
                      ? null
                      : () {
                          setState(() => paused = !paused);
                          if (paused) {
                            player!.pause();
                          } else {
                            resume();
                          }
                        },
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
