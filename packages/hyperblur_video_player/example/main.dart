import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hyperblur_video_player/hyperblur_video_player.dart';
import 'package:video_player/video_player.dart';

late final HyperBlurVideoPlayers players;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  players = HyperBlurVideoPlayers.install();
  runApp(
    MaterialApp(
      theme: ThemeData.dark(),
      debugShowCheckedModeBanner: false,
      home: const Demo(),
    ),
  );
}

class Demo extends StatefulWidget {
  const Demo({super.key});
  @override
  State<Demo> createState() => _DemoState();
}

class _DemoState extends State<Demo> {
  late final Future<File> source;
  VideoPlayerController? controller;
  String selection = 'Buffer next frame';
  String? error;

  @override
  void initState() {
    super.initState();
    source = prepare();
    unawaited(open(selection));
  }

  Future<File> prepare() async {
    final data = await rootBundle.load('reel.mp4');
    final dir = await Directory.systemTemp.createTemp('hyperblur');
    return File('${dir.path}/clip.mp4').writeAsBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  }

  Future<void> open(String next) async {
    final previous = controller;
    setState(() {
      controller = null;
      selection = next;
      error = null;
    });
    VideoPlayerController? pending;
    try {
      await previous?.dispose();
      final clip = await source;
      if (!mounted) return;
      if (next == 'Original') {
        players.disable(clip);
      } else {
        players.enable(
          clip,
          HyperBlurPlayback(
            mode: HyperBlurVideoMode.panel,
            panel: const Rect.fromLTRB(.08, .14, .72, .62),
            cornerRadius: 68,
            renderAhead: next == 'Buffer next frame',
          ),
        );
      }
      pending = VideoPlayerController.file(clip);
      await pending.initialize();
      if (!mounted) return;
      await pending.setLooping(true);
      await pending.play();
      if (!mounted) return;
      setState(() => controller = pending);
      pending = null;
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      await pending?.dispose();
    }
  }

  @override
  void dispose() {
    unawaited(cleanup());
    super.dispose();
  }

  Future<void> cleanup() async {
    await controller?.dispose();
    try {
      final file = await source;
      players.disable(file);
      await file.parent.delete(recursive: true);
    } on FileSystemException {
      // The temporary file may have been evicted already.
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: error != null
                    ? Text(error!)
                    : c == null
                    ? const CircularProgressIndicator()
                    : AspectRatio(
                        aspectRatio: c.value.aspectRatio,
                        child: VideoPlayer(c),
                      ),
              ),
            ),
            if (c != null)
              ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: c,
                builder: (_, v, child) => Row(
                  children: [
                    IconButton(
                      onPressed: v.isPlaying ? c.pause : c.play,
                      icon: Icon(v.isPlaying ? Icons.pause : Icons.play_arrow),
                    ),
                    Expanded(
                      child: VideoProgressIndicator(c, allowScrubbing: false),
                    ),
                    IconButton(
                      onPressed: () => c.seekTo(Duration.zero),
                      icon: const Icon(Icons.replay),
                    ),
                  ],
                ),
              ),
            Wrap(
              spacing: 8,
              children: [
                for (final name in [
                  'Original',
                  'On demand',
                  'Buffer next frame',
                ])
                  ChoiceChip(
                    label: Text(name),
                    selected: selection == name,
                    onSelected: c == null && error == null
                        ? null
                        : (yes) {
                            if (yes) unawaited(open(name));
                          },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
