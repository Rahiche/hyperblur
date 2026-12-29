import 'package:flutter/material.dart';
import 'package:hyperblur/hyperblur.dart';

void main() {
  runApp(const HyperBlurExampleApp());
}

class HyperBlurExampleApp extends StatefulWidget {
  const HyperBlurExampleApp({super.key});

  @override
  State<HyperBlurExampleApp> createState() => _HyperBlurExampleAppState();
}

class _HyperBlurExampleAppState extends State<HyperBlurExampleApp> {
  double _sigma = 28.0;
  HyperBlurTier _tier = HyperBlurTier.balanced;
  bool _full = false;
  Offset _cardOffset = Offset.zero;

  @override
  void initState() {
    super.initState();
    HyperBlurShaders.warmUp();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(
        body: LayoutBuilder(
          builder: (context, constraints) {
            final dpr = MediaQuery.devicePixelRatioOf(context);
            final grid = HyperBlurMath.coarseGrid(
              constraints.biggest * dpr,
              (_sigma * dpr).clamp(1.0, 512.0),
            );
            return HyperBlurScope(
              background: const SizedBox.expand(child: _NeonBackdrop()),
              sigma: _sigma,
              tier: _tier,
              sampleFullImage: _full,
              overlay: Center(
                child: Transform.translate(
                  offset: _cardOffset,
                  child: GestureDetector(
                    onPanUpdate: (details) {
                      setState(() => _cardOffset += details.delta);
                    },
                    child: SizedBox(
                      width: 340,
                      child: HyperBlurCard(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'HyperBlur',
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.5,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Drag this Liquid Glass card • σ = ${_sigma.toStringAsFixed(0)} logical px • interior grid ${grid.width}×${grid.height}',
                              style: TextStyle(
                                fontSize: 13,
                                color: Colors.white.withValues(alpha: 0.8),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Slider(
                              value: _sigma,
                              min: 4,
                              max: 72,
                              onChanged: (v) => setState(() => _sigma = v),
                            ),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Sample full image'),
                              value: _full,
                              onChanged: (v) => setState(() => _full = v),
                            ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final t in HyperBlurTier.values)
                                  ChoiceChip(
                                    label: Text(t.name),
                                    selected: _tier == t,
                                    onSelected: (_) =>
                                        setState(() => _tier = t),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _NeonBackdrop extends StatelessWidget {
  const _NeonBackdrop();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0A0F24), Color(0xFF1A103D), Color(0xFF0D2B45)],
        ),
      ),
      child: Stack(
        children: const [
          Positioned(
            top: 80,
            left: 60,
            child: _GlowOrb(size: 260, color: Color(0xFFFF3CAC)),
          ),
          Positioned(
            bottom: 90,
            right: 50,
            child: _GlowOrb(size: 320, color: Color(0xFF2B86C5)),
          ),
          Positioned(
            top: 260,
            right: 140,
            child: _GlowOrb(size: 180, color: Color(0xFFFFA62B)),
          ),
        ],
      ),
    );
  }
}

class _GlowOrb extends StatelessWidget {
  const _GlowOrb({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(colors: [color, color.withValues(alpha: 0.0)]),
      ),
    );
  }
}
