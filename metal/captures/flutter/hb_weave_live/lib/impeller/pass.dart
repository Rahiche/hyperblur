part of '../main.dart';

const _pass = MethodChannel('weave/pass');
String? _passDevice;
final direct = env['HB_DIRECT'] == '1';
const passMarkers = {
  'chip': 17,
  'write': 18,
  'layer': 19,
  'tent': 20,
  'tent8': 21,
};
final _markers = <String, ui.Image>{};
void tagPass(Canvas canvas, String method) =>
    canvas.drawImage(_markers[method]!, Offset.zero, Paint());

Future<void> setupPass() async {
  if (!Platform.isMacOS || sigma != 64 || width % 32 != 0 || resident) {
    throw UnsupportedError(
      'Use the macOS profile lab, a 32-aligned width, animated input and sigma 64',
    );
  }
  if (direct) {
    for (final method in methods.where(passMarkers.containsKey)) {
      _markers[method] = raster(
        passMarkers[method]!,
        13,
        (c) => c.drawColor(const Color(0xfffc00fc), BlendMode.src),
      );
    }
  }
  _passDevice = await _pass.invokeMethod<String>('setup', {
    'shader':
        '${await _metalSource}\n${await rootBundle.loadString("pass.metal")}',
    'width': width,
  });
}

// Only the top-left knots are valid in this tagged snapshot. A linear
// draw expands them, keeping the first knot at (0, 0) in physical pixels.
void drawChip(Canvas c, ui.Image tagged) {
  final w = tagged.width - 1, h = tagged.height;
  final nx = w / 32 + 1, ny = (h / 32).ceilToDouble() + 1;
  c.save();
  c.clipRect(
    Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    doAntiAlias: false,
  );
  c.drawImageRect(
    tagged,
    Rect.fromLTWH(0, 0, nx, ny),
    Rect.fromLTWH(-16, -16, 32 * nx, 32 * ny),
    Paint()..filterQuality = FilterQuality.low,
  );
  c.restore();
}

// Read one valid texel to wait for the packed picture. The pixels used
// for scoring come from CARenderer, never the full-screen Metal draw.
Future<ui.Image> composeLayer(ui.Image packed) async {
  final w = packed.width, h = packed.height;
  await bytes(raster(1, 1, (c) => c.drawImage(packed, Offset.zero, Paint())));
  packed.dispose();
  final raw = (await _pass.invokeMethod<Uint8List>('compose'))!;
  if (raw.length != w * h * 4) {
    throw StateError('WEAVE_FAILED Bad layer readback');
  }
  final ready = Completer<ui.Image>();
  ui.decodeImageFromPixels(raw, w, h, ui.PixelFormat.bgra8888, ready.complete);
  return ready.future;
}

// Optional verification with the actual live Flutter IOSurface, after
// the same layer mirror used for timing. One outstanding frame at a time.
bool screenReady = false;
final _pose = ValueNotifier<(String, int, double)>(('clear', 0, 0));

class _ScreenProbe extends CustomPainter {
  _ScreenProbe() : super(repaint: _pose);
  @override
  bool shouldRepaint(_ScreenProbe oldDelegate) => false;
  @override
  void paint(Canvas canvas, Size size) {
    final (method, index, time) = _pose.value;
    canvas.scale(size.width / width, size.height / height);
    if (passMarkers.containsKey(method)) tagPass(canvas, method);
    paintScene(canvas, index, time, filtered: method == 'enginePaint');
  }
}

Future<void> startCapture() async {
  runApp(CustomPaint(painter: _ScreenProbe()));
  await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
  // Let the runner finish its initial window resize.
  await Future<void>.delayed(const Duration(milliseconds: 500));
  for (int i = 0; i < 20; i++) {
    if (await _pass.invokeMethod<bool>('observing') == true) {
      screenReady = true;
      return;
    }
    _pose.value = ('clear', 0, (i + 1) / 60);
    await WidgetsBinding.instance.endOfFrame;
  }
  throw StateError('WEAVE_FAILED No Flutter layer');
}

Future<ui.Image> captureScene(String method, int index, double time) async {
  final pending = _pass.invokeMethod<Uint8List>('capture');
  _pose.value = (method, index, time);
  final raw = (await pending.timeout(const Duration(seconds: 5)))!;
  if (raw.length != width * height * 4) {
    throw StateError('WEAVE_FAILED Wrong window size');
  }
  final ready = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    raw,
    width,
    height,
    ui.PixelFormat.bgra8888,
    ready.complete,
  );
  return ready.future;
}
