import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyperblur/hyperblur.dart';

void main() {
  group('HyperBlurMath', () {
    test('selects power-of-two scales across sigma ranges', () {
      expect(HyperBlurMath.scaleForSigma(3.0), 1);
      expect(HyperBlurMath.scaleForSigma(8.0), 4);
      expect(HyperBlurMath.scaleForSigma(16.0), 8);
      expect(HyperBlurMath.scaleForSigma(32.0), 16);
      expect(HyperBlurMath.scaleForSigma(64.0), 32);
      expect(HyperBlurMath.scaleForSigma(256.0), greaterThanOrEqualTo(64));
    });

    test('conserves Gaussian variance across downsampling and B-spline', () {
      final sigmaRes64 = HyperBlurMath.residualSigma(64.0, 32);
      expect(sigmaRes64, closeTo(1.8930, 0.001));

      final sigmaRes4 = HyperBlurMath.residualSigma(4.0, 4);
      expect(sigmaRes4, closeTo(0.7672, 0.001));
    });

    test('computes ceil(H/S) exact UV registration for 4K UHD', () {
      final grid = HyperBlurMath.coarseGrid(const Size(3840, 2160), 64.0);
      expect(grid.scale, 32);
      expect(grid.width, 120);
      expect(grid.height, 68);
      expect(grid.uvScaleX, closeTo(1.0, 1e-6));
      expect(grid.uvScaleY, closeTo(2160.0 / (68.0 * 32.0), 1e-6));
    });

    test('computes temporal Peclet number and recommends tiers', () {
      final slowPe = HyperBlurMath.temporalPeclet(
        velocityPxPerFrame: 1.26,
        sigma: 64.0,
      );
      final fastPe = HyperBlurMath.temporalPeclet(
        velocityPxPerFrame: 16.0,
        sigma: 64.0,
      );
      expect(slowPe, lessThan(0.15));
      expect(fastPe, greaterThan(0.5));

      expect(
        HyperBlurMath.recommendTier(
          sigma: 64.0,
          hasCrispTextOrWireframes: true,
        ),
        HyperBlurTier.exact,
      );
      expect(
        HyperBlurMath.recommendTier(sigma: 64.0, velocityPxPerFrame: 1.5),
        HyperBlurTier.temporal,
      );
      expect(
        HyperBlurMath.recommendTier(sigma: 64.0, velocityPxPerFrame: 20.0),
        HyperBlurTier.fast,
      );
    });
  });

  group('HyperBlur widgets', () {
    testWidgets('HyperBlur renders child cleanly across tiers', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: Colors.indigo),
                Center(
                  child: HyperBlurGlass(
                    sigma: 28,
                    tier: HyperBlurTier.balanced,
                    child: Text('Liquid Glass'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('Liquid Glass'), findsOneWidget);
      expect(find.byType(HyperBlur), findsOneWidget);
    });

    testWidgets('HyperBlur bypasses BackdropFilter when disabled', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: HyperBlur(
              enabled: false,
              sigma: 32,
              child: Text('Sharp'),
            ),
          ),
        ),
      );

      expect(find.text('Sharp'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
    });
  });
}
