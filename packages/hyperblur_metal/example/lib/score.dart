import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:hyperblur_metal/hyperblur_metal.dart';

import 'study.dart';
import 'wipe.dart';

const numberStyle = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);
const labelStyle = TextStyle(
  fontSize: 12,
  fontWeight: FontWeight.w600,
  color: muted,
);

class Score extends StatelessWidget {
  const Score({
    super.key,
    required this.data,
    required this.busy,
    required this.start,
  });
  final List<Sample> data;
  final bool busy;
  final VoidCallback? start;

  @override
  Widget build(BuildContext context) {
    final rows = [
      for (final method in MetalBlurMethod.values)
        data.where((s) => s.method == method).toList(),
    ];
    final med = [
      for (final r in rows)
        r.isEmpty ? 0.0 : percentile(r.map((s) => s.gpu).toList(), .5),
    ];
    final best = math.min(med[1], med[2]);
    final gain = best == 0 ? 0 : (100 * (1 - med.first / best)).round();
    final maxMs = med.reduce(math.max);
    final comparison = gain == 0
        ? 'Same rounded GPU time'
        : '${gain.abs()}% ${gain > 0 ? "less" : "more"} GPU time';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: stroke),
      ),
      child: Padding(
        padding: const EdgeInsets.all(19),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Metal benchmark',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
            const SizedBox(height: 5),
            const Text(
              '60 moving frames per filter   ·   ms',
              style: TextStyle(color: muted, fontSize: 13),
            ),
            const SizedBox(height: 22),
            const Row(
              children: [
                Expanded(child: Text('Filter', style: labelStyle)),
                SizedBox(
                  width: 54,
                  child: Text(
                    'GPU',
                    style: labelStyle,
                    textAlign: TextAlign.right,
                  ),
                ),
                SizedBox(
                  width: 54,
                  child: Text(
                    'p95',
                    style: labelStyle,
                    textAlign: TextAlign.right,
                  ),
                ),
                SizedBox(
                  width: 54,
                  child: Tooltip(
                    message:
                        'Median time from Dart request to texture notification',
                    child: Text(
                      'Total',
                      style: labelStyle,
                      textAlign: TextAlign.right,
                    ),
                  ),
                ),
              ],
            ),
            for (int i = 0; i < 3; i++) ...[
              const SizedBox(height: 15),
              DefaultTextStyle(
                style: numberStyle.copyWith(
                  fontSize: 14,
                  color: i == 0 ? mint : Colors.white,
                  fontWeight: i == 0 ? FontWeight.w600 : FontWeight.normal,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        names[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    for (final n in [
                      med[i],
                      if (data.isEmpty) ...[
                        0.0,
                        0.0,
                      ] else ...[
                        percentile(rows[i].map((s) => s.gpu).toList(), .95),
                        percentile(rows[i].map((s) => s.elapsed).toList(), .5),
                      ],
                    ])
                      SizedBox(
                        width: 54,
                        child: Text(
                          data.isEmpty ? '–' : n.toStringAsFixed(2),
                          textAlign: TextAlign.right,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 7),
              LinearProgressIndicator(
                borderRadius: BorderRadius.circular(3),
                minHeight: 4,
                backgroundColor: stroke,
                color: i == 0 ? mint : purple,
                value: maxMs > 0 ? med[i] / maxMs : 0,
              ),
            ],
            const SizedBox(height: 20),
            Text(
              busy
                  ? 'Timing all three filters…'
                  : data.isEmpty
                  ? 'Ready to measure'
                  : comparison,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w600,
                color: data.isNotEmpty && gain > 0 && !busy
                    ? mint
                    : Colors.white,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              busy
                  ? 'Warming up and rotating filter order'
                  : data.isEmpty
                  ? 'Compare at the selected settings'
                  : 'HyperBlur vs ${best == med[1] ? "MPS" : "Core Image"} at the median',
              style: const TextStyle(color: muted, fontSize: 13),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              height: 43,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: mint,
                  foregroundColor: ink,
                ),
                icon: const Icon(Icons.speed_rounded),
                onPressed: start,
                label: Text(busy ? 'Measuring…' : 'Run benchmark'),
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'GPU includes the pan and blur. Total includes the Dart round trip up to texture notification. Display time is excluded.',
              style: TextStyle(color: muted, fontSize: 12, height: 1.45),
            ),
          ],
        ),
      ),
    );
  }
}
