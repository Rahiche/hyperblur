/// Sub-millisecond Gaussian blur and 120Hz Liquid Glass widgets for Flutter.
///
/// Powered by Blue-Noise Rotated Centrosymmetric (`BN-RC`) sampling,
/// linear-light variance-conserving multi-scale math, 3×3 variance-clamped
/// temporal stabilization, and Sigg & Hadwiger 4-tap Cubic B-Spline GPU
/// reconstruction.
library;

export 'src/hyperblur_pipeline.dart';
export 'src/hyperblur_scope.dart';
export 'src/hyperblur_shaders.dart';
export 'src/hyperblur_tier.dart';
export 'src/hyperblur_widget.dart';
