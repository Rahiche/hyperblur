part of 'main.dart';

// Compare nearest-pixel tracking with stationary samples. The latter
// distinguish temporal changes from spatial noise in a display conversion.
final quarters = env['HB_QUARTERS'] == '1';
Future<void> fine() async {
  final substeps = quarters ? 4 : 1;
  if (width < 960) throw ArgumentError('Need at least 960 pixels');
  for (final kind in [1, 2, 3, 4, if (quarters) 5]) {
    final stationary = <String, Uint8List>{};
    final previous = <String, Uint8List>{};
    for (int t = 0; t < 32 * substeps; t++) {
      final shift = t / substeps;
      final vertical = kind == 3 || kind == 5;
      final dx = vertical ? 0 : shift.round();
      final dy = vertical ? shift.round() : 0;
      final src = scene(-1 - kind, shift);
      for (final m in methods) {
        final raw = await bytes(
          await render(src, m, index: -1 - kind, time: shift),
        );
        final before = previous[m];
        final current = Uint8List(
          ((height - 448 + 7) ~/ 8) * ((width - 448 + 7) ~/ 8) * 3,
        );
        final fixed = Uint8List(current.length);
        final last = stationary[m];
        final fixedStep = [0, 0, 0], fixedSse = [0, 0, 0];
        final low = [255, 255, 255],
            high = [0, 0, 0],
            maxStep = [0, 0, 0],
            sse = [0, 0, 0];
        int n = 0;
        for (int y = 224; y < height - 224; y += 8) {
          for (int x = 224; x < width - 224; x += 8) {
            final p = 4 * (width * (y - dy) + x - dx);
            for (int k = 0; k < 3; k++) {
              final value = raw.getUint8(p + k);
              current[n] = value;
              fixed[n] = raw.getUint8(4 * (width * y + x) + k);
              if (last != null) {
                final change = (fixed[n] - last[n]).abs();
                fixedStep[k] = math.max(change, fixedStep[k]);
                fixedSse[k] += change * change;
              }
              low[k] = math.min(low[k], value);
              high[k] = math.max(high[k], value);
              if (before != null) {
                final d = (value - before[n]).abs();
                maxStep[k] = math.max(d, maxStep[k]);
                sse[k] += d * d;
              }
              n++;
            }
          }
        }
        if (n != current.length) throw StateError('Incorrect sample count');
        rows.add({
          'method': m,
          'kind': kind,
          'shift': shift,
          'low': low,
          'high': high,
          'maxStep': maxStep,
          'sse': sse,
          'fixedStep': fixedStep,
          'fixedSse': fixedSse,
          'n': n ~/ 3,
        });
        previous[m] = current;
        stationary[m] = fixed;
      }
      src.dispose();
    }
  }
  await done();
}
