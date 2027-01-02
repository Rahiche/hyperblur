import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperblur/weave.dart';

Future<ui.Image> _image(int w, int h, Uint8List data) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(data);
  final desc = ui.ImageDescriptor.raw(
    buffer,
    width: w,
    height: h,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  final codec = await desc.instantiateCodec();
  final img = (await codec.getNextFrame()).image;
  codec.dispose();
  desc.dispose();
  buffer.dispose();
  return img;
}

// Independent description in integer footprint coordinates.
Iterable<(int, int)> _locations(int x, int y) sync* {
  const p = [0, 6, 4, 7, 1, 5, 2, 3];
  final s =
      (x % 2) * 3 ^
      (y % 2) * 2 ^
      ((x >> 1) % 2) * 5 ^
      ((x >> 2) % 2) * 3 ^
      ((y >> 1) % 2) * 7;
  int sub(int k, int mask, int phase) =>
      2 * k + ((k ^ phase ^ (mask >> (k ~/ 2))) & 1);
  for (int i = 0; i < 8; i++) {
    yield (sub(i, 2, y), sub(p[i] ^ s, 2, x));
  }
}

void main() {
  test('Each footprint once per period and complete adjacent marginals', () {
    final all = <(int, int)>{};
    for (int y = -2; y < 2; y++) {
      for (int x = -4; x < 4; x++) {
        final here = _locations(x, y);
        all.addAll(here);
        expect(
          here.followedBy(_locations(x + 1, y)).map((p) => p.$2).toSet(),
          hasLength(16),
        );
        expect(
          here.followedBy(_locations(x, y + 1)).map((p) => p.$1).toSet(),
          hasLength(16),
        );
      }
    }
    expect(all, hasLength(256));
  });

  test('Rejects unsupported widths', () async {
    for (final s in [double.nan, double.infinity, 47.99, 64.01]) {
      await expectLater(HyperBlurWeave.load(sigma: s), throwsRangeError);
    }
  });

  for (final sampling in WeaveSampling.values) {
    testWidgets(
      'Flutter $sampling grid matches a 96-tap scalar reference into the corners',
      (tester) async {
        await tester.runAsync(() async {
          HyperBlurWeave weave;
          try {
            weave = await HyperBlurWeave.load(sampling: sampling);
          } on UnsupportedError {
            // Flutter 3.35 has no runtime shader filtering parameter.
            return;
          }
          const w = 383, h = 265;
          final rng = math.Random(41);
          final pixels = Uint8List.fromList([
            for (int i = 0; i < w * h; i++) ...[
              rng.nextInt(256),
              i % w % 32 == 1 ? 255 : 0,
              i ~/ w % 32 == 12 ? 255 : 0,
              255,
            ],
          ]);
          final src = await _image(w, h, pixels);
          final field = weave.processImage(src);
          expect(field.image.width, 13);
          expect(field.image.height, 10);
          weave.dispose();
          expect(() => weave.processImage(src), throwsStateError);
          src.dispose();
          final result = (await field.image.toByteData())!;
          const weights = [
            .19770035,
            .15226459,
            .09031957,
            .04126257,
            .01451851,
            .00393441,
          ];
          double tap(int i) => weights[i < 0 ? -1 - i : i];
          // Expand the six quartets independently into integer pixel weights.
          final mass = [
            for (int j = 0; j < 3; j++) weights[2 * j] + weights[2 * j + 1],
          ];
          final [a, b, c] = mass;
          final quadrant = [
            [a * a - c * (b + c), a * b, c / 2],
            [a * b, b * (b + c), 0.0],
            [c / 2, 0.0, 0.0],
          ];
          int band(int i) => (i < 0 ? -1 - i : i) ~/ 2;
          double weight(int i, int j) {
            final x = band(i), y = band(j);
            return tap(i) * tap(j) * quadrant[x][y] / (mass[x] * mass[y]);
          }

          final grid = <(int, int), List<double>>{};
          for (int y = -6; y < 15; y++) {
            for (int x = -6; x < 18; x++) {
              final sum = [0.0, 0.0, 0.0];
              if (sampling != WeaveSampling.sparse) {
                // The CPU reference sums individual pixels, including clamped
                // partial tiles. 383×265 cannot use any aligned mip level.
                for (int r = 0; r < 32; r++) {
                  for (int q = 0; q < 32; q++) {
                    final u = (32 * x + q).clamp(0, w - 1);
                    final v = (32 * y + r).clamp(0, h - 1);
                    for (int c = 0; c < 3; c++) {
                      sum[c] += pixels[(v * w + u) * 4 + c] / 1024;
                    }
                  }
                }
              } else {
                for (final (a, b) in _locations(x, y)) {
                  for (int k = 0; k < 4; k++) {
                    final u = (32 * x + 2 * a + k % 2).clamp(0, w - 1),
                        v = (32 * y + 2 * b + k ~/ 2).clamp(0, h - 1);
                    for (int c = 0; c < 3; c++) {
                      sum[c] += pixels[(v * w + u) * 4 + c] / 32;
                    }
                  }
                }
              }
              grid[(x, y)] = sum;
            }
          }
          for (int y = 0; y < 10; y++) {
            for (int x = 0; x < 13; x++) {
              for (int c = 0; c < 3; c++) {
                double value = 0;
                for (int j = -6; j < 6; j++) {
                  for (int i = -6; i < 6; i++) {
                    value += grid[(x + i, y + j)]![c] * weight(i, j);
                  }
                }
                expect(
                  result.getUint8((y * 13 + x) * 4 + c),
                  closeTo(value, 1.6),
                  reason: '($x,$y) channel $c',
                );
              }
            }
          }
          field.dispose();
        });
      },
    );
  }
  testWidgets(
    'Rebinding leaves prior fields intact and drawing respects alpha and clipping',
    (tester) async {
      await tester.runAsync(() async {
        HyperBlurWeave weave;
        try {
          weave = await HyperBlurWeave.load(sigma: 48, combine: true);
          expect(weave.combined, ui.ImageFilter.isShaderFilterSupported);
        } on UnsupportedError {
          return;
        }
        Future<HyperBlurWeaveField> solid(int w, int h, List<int> rgba) async {
          final src = await _image(
            w,
            h,
            Uint8List.fromList([for (int i = 0; i < w * h; i++) ...rgba]),
          );
          final result = weave.processImage(src);
          src.dispose();
          return result;
        }

        final left = await solid(1, 1, [64, 24, 12, 128]);
        final right = await solid(67, 35, [0, 255, 32, 255]);
        weave.dispose();
        final rec = ui.PictureRecorder();
        final c = ui.Canvas(rec);
        left.draw(c, const ui.Rect.fromLTWH(3, 2, 16, 10));
        right.draw(c, const ui.Rect.fromLTWH(21, 2, 16, 10));
        final picture = rec.endRecording();
        final output = await picture.toImage(40, 14);
        picture.dispose();
        final raw = (await output.toByteData())!;
        for (int y = 0; y < 14; y++) {
          for (int x = 0; x < 40; x++) {
            final color =
                (y < 2 || y >= 12 || x < 3 || x >= 37 || (x >= 19 && x < 21))
                ? [0, 0, 0, 0]
                : x < 19
                ? [64, 24, 12, 128]
                : [0, 255, 32, 255];
            for (int k = 0; k < 4; k++) {
              expect(raw.getUint8((y * 40 + x) * 4 + k), closeTo(color[k], 1));
            }
          }
        }
        output.dispose();
        left.dispose();
        right.dispose();
      });
    },
  );

  testWidgets('Live integrates the moving mask that makes sparse Weave flash', (
    tester,
  ) async {
    await tester.runAsync(() async {
      HyperBlurWeave weave;
      try {
        weave = await HyperBlurWeave.load();
      } on UnsupportedError {
        return;
      }
      const size = 512;
      final mask = Uint8List(size * size * 4);
      for (int i = 3; i < mask.length; i += 4) {
        mask[i] = 255;
      }
      for (int y = 0; y < size ~/ 32; y++) {
        for (int x = 0; x < size ~/ 32; x++) {
          for (final (u, v) in _locations(x, y)) {
            for (int k = 0; k < 4; k++) {
              final px = 32 * x + 2 * u + k % 2, py = 32 * y + 2 * v + k ~/ 2;
              mask[(py * size + px) * 4] = 255;
              mask[(py * size + (px + 2) % size) * 4 + 1] = 255;
            }
          }
        }
      }
      final src = await _image(size, size, mask);
      final field = weave.processImage(src);
      final raw = (await field.image.toByteData())!;
      final i = (field.image.width * 8 + 8) * 4;
      expect(raw.getUint8(i), greaterThanOrEqualTo(253));
      expect(raw.getUint8(i + 1), lessThanOrEqualTo(2));
      field.dispose();
      weave.dispose();
      for (final mip in [true, false]) {
        final live = await HyperBlurWeave.live(useMipmaps: mip);
        final recorder = ui.PictureRecorder();
        final c = ui.Canvas(recorder);
        live.drawLive(c, src);
        final picture = recorder.endRecording();
        final img = await picture.toImage(size, size);
        picture.dispose();
        final data = (await img.toByteData())!;
        for (int y = 200; y < 312; y += 7) {
          for (int x = 200; x < 312; x += 7) {
            final idx = (y * size + x) * 4;
            expect(data.getUint8(idx), closeTo(8, 1));
            expect(data.getUint8(idx + 1), closeTo(8, 1));
            expect(data.getUint8(idx + 3), 255);
          }
        }
        img.dispose();
        live.dispose();
        live.dispose();
        final rec = ui.PictureRecorder();
        expect(() => live.drawLive(ui.Canvas(rec), src), throwsStateError);
        rec.endRecording().dispose();
      }
      src.dispose();
    });
  });

  testWidgets(
    'Live handles tiny premultiplied images under a translated clip',
    (tester) async {
      await tester.runAsync(() async {
        HyperBlurWeave live;
        try {
          live = await HyperBlurWeave.live();
        } on UnsupportedError {
          return;
        }
        final src = await _image(
          3,
          2,
          Uint8List.fromList([
            for (int i = 0; i < 6; i++) ...[57, 20, 3, 99],
          ]),
        );
        final rec = ui.PictureRecorder();
        final canvas = ui.Canvas(rec)
          ..translate(2, 2)
          ..scale(2);
        canvas.clipRect(const ui.Rect.fromLTWH(1, 0, 2, 2));
        live.drawLive(canvas, src);
        final picture = rec.endRecording();
        final output = await picture.toImage(10, 8);
        picture.dispose();
        final bytes = (await output.toByteData())!;
        for (int y = 0; y < 8; y++) {
          for (int x = 0; x < 10; x++) {
            final want = x >= 4 && x < 8 && y >= 2 && y < 6
                ? [57, 20, 3, 99]
                : [0, 0, 0, 0];
            for (int k = 0; k < 4; k++) {
              expect(bytes.getUint8((10 * y + x) * 4 + k), closeTo(want[k], 1));
            }
          }
        }
        output.dispose();
        src.dispose();
        live.dispose();
      });
    },
  );
}
