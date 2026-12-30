import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperblur/hyperblur.dart';

int offset(int x, int y, int i) {
  const a = [37, 101, 53, 73], b = [59, 29, 113, 47];
  const c = [5, 17, 83, 131], d = [23, 37, 47, 53];
  final s = (a[i] * x + b[i] * y + c[i]) % 251;
  final t = (s * s + d[i]) % 251;
  return t * t % 251;
}

Iterable<(int, int)> samples(HyperBlurSparsePattern? p, int x, int y) sync* {
  if (p == null) {
    for (int i = 0; i < 256; i++) {
      yield (i % 16, i ~/ 16);
    }
  } else if (p == HyperBlurSparsePattern.minimax) {
    const layout = [6, 10, 1, 13, 8, 2, 15, 5, 3, 9, 4, 14, 11, 7, 12, 0];
    const phase = [0, 15, 6, 9, 3, 12, 5, 10, 13, 2, 11, 4, 14, 1, 8, 7];
    for (int i = 0; i < 16; i++) {
      yield (layout[i] ^ phase[4 * (x % 4) + y % 4], i);
    }
  } else if (p == HyperBlurSparsePattern.spectral) {
    const layout = [0, 11, 14, 5, 7, 12, 9, 2, 13, 6, 3, 8, 10, 1, 4, 15];
    const phase = [0, 11, 7, 12, 9, 2, 14, 5, 1, 10, 6, 13, 8, 3, 15, 4];
    for (int i = 0; i < 16; i++) {
      yield (layout[i] ^ phase[4 * (x % 4) + y % 4], i);
    }
  } else {
    final k = p == HyperBlurSparsePattern.shuffled ? 1 : 2;
    for (int r = 0; r < 4 ~/ k; r++) {
      for (int c = 0; c < 4; c++) {
        yield (
          4 * c + (k * r + offset(x, y, c)) % 4,
          4 * k * r + (k * c + offset(y + 67, x + 97, r)) % (4 * k),
        );
      }
    }
  }
}

void main() {
  test('Shuffled strata hit each row and column exactly once', () {
    for (int i = -2; i < 125; i++) {
      final s = samples(HyperBlurSparsePattern.shuffled, i, i - 3).toList();
      expect(s.map((p) => p.$1).toSet(), hasLength(16));
      expect(s.map((p) => p.$2).toSet(), hasLength(16));
      expect(s.map((p) => (p.$1 ~/ 4, p.$2 ~/ 4)).toSet(), hasLength(16));
    }
    expect(
      () => HyperBlurAtlasPipeline.experimental(levels: 3),
      throwsArgumentError,
    );
  });

  testWidgets('Experimental or dense fallback matches clamped pixel means', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await HyperBlurShaders.warmUp(strict: true);
      const w = 203, h = 165;
      final pixels = Uint8List.fromList([
        for (int i = 0; i < w * h; ++i) ...[
          (i * 37 + i ~/ 9) % 256,
          i % w % 32 == 9 ? 255 : 0,
          i ~/ w % 32 == 17 ? 255 : 0,
          255,
        ],
      ]);
      final buf = await ui.ImmutableBuffer.fromUint8List(pixels);
      final desc = ui.ImageDescriptor.raw(
        buf,
        width: w,
        height: h,
        pixelFormat: ui.PixelFormat.rgba8888,
      );
      final codec = await desc.instantiateCodec();
      final input = (await codec.getNextFrame()).image;
      codec.dispose();
      desc.dispose();
      buf.dispose();
      for (final mode in HyperBlurSparsePattern.values) {
        final pipeline = HyperBlurAtlasPipeline.experimental(pattern: mode);
        expect(pipeline.usedSparsePattern, isNull);
        expect(pipeline.sigmas.length, 5);
        for (int frame = 0; frame < 2; frame++) {
          final out = pipeline.reduceImage(input)!;
          expect(out.width, 11);
          expect(out.height, 10);
          final raw = (await out.toByteData())!;
          final active = pipeline.usedSparsePattern;
          if (pipeline.usedBilinearReduction) expect(active, mode);
          for (int y = 0; y < out.height; y++) {
            for (int x = 0; x < out.width; x++) {
              final xy = samples(active, x - 2, y - 2).toList();
              final sum = [0, 0, 0, 0];
              for (final (u, v) in xy) {
                for (int k = 0; k < 4; k++) {
                  final ix = ((x - 2) * 32 + 2 * u + k % 2).clamp(0, w - 1);
                  final iy = ((y - 2) * 32 + 2 * v + k ~/ 2).clamp(0, h - 1);
                  for (int c = 0; c < 4; c++) {
                    sum[c] += pixels[(iy * w + ix) * 4 + c];
                  }
                }
              }
              for (int c = 0; c < 4; c++) {
                expect(
                  raw.getUint8((y * out.width + x) * 4 + c),
                  closeTo(sum[c] / (4 * xy.length), 2),
                  reason: '$active at $x,$y channel $c',
                );
              }
            }
          }
          out.dispose();
        }
        pipeline.dispose();
        expect(pipeline.reduceImage(input), isNull);
      }
      input.dispose();
    });
  });
}
