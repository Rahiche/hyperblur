part of 'main.dart';

const block = 4;
final paired = env['HB_PAIRED'] == '1';
final resident = env['HB_RESIDENT'] == '1';
final seed = int.parse(env['HB_SEED'] ?? '812');
final motionIndex = int.parse(env['HB_SCENE'] ?? '0');
final pool = <ui.Image>[];

typedef Pose = ({String method, int pose, int group, bool measure});

// Each short block draws the same five successive poses for all methods
// in independently shuffled order. Drop the first frame after a switch.
class Schedule {
  final steps = <Pose>[];
  final tags = <int, int>{};
  final timings = <int, ui.FrameTiming>{};
  Schedule() {
    if (samples % block != 0) {
      throw ArgumentError('Use a multiple of four samples');
    }
    for (final m in methods) {
      for (int i = 0; i < 20; i++) {
        steps.add((method: m, pose: i, group: -1, measure: false));
      }
    }
    for (int g = 0; g < repeat * samples ~/ block; g++) {
      final order = [...methods]..shuffle(math.Random(seed + g * 1147));
      for (final m in order) {
        for (int j = 0; j <= block; j++) {
          steps.add((
            method: m,
            pose: g * block + j,
            group: g,
            measure: j != 0,
          ));
        }
      }
    }
  }
  bool record(List<ui.FrameTiming> batch, int frame) {
    for (final f in batch) {
      final slot = tags[f.frameNumber];
      if (slot != null) timings[slot] = f;
    }
    if (frame < steps.length ||
        (frame < steps.length + 30 &&
            timings.length < repeat * samples * methods.length)) {
      return false;
    }
    final bad = <int>{};
    for (int i = 0; i < steps.length; i++) {
      if (steps[i].measure && !timings.containsKey(i)) bad.add(steps[i].group);
    }
    if (bad.length > repeat * samples ~/ block * .10) {
      throw StateError(
        'Too many missing groups ${bad.length} timings ${timings.length} tags ${tags.length}',
      );
    }

    for (int r = 0; r < repeat; r++) {
      for (final m in methods) {
        final slots = timings.keys.where((k) {
          final s = steps[k];
          return !bad.contains(s.group) &&
              s.method == m &&
              s.group * block ~/ samples == r;
        }).toList()..sort();
        if (slots.isEmpty) throw StateError('Missing labels');
        final frames = [for (final k in slots) timings[k]!];
        addTiming(m, frames, [for (final k in slots) steps[k].group]);
      }
    }
    return true;
  }
}

void addTiming(String name, List<ui.FrameTiming> frames, [List<int>? groups]) {
  rows.add({
    'method': name,
    'groups': ?groups,
    'buildStart': [
      for (final f in frames)
        f.timestampInMicroseconds(ui.FramePhase.buildStart),
    ],
    'raster': [for (final f in frames) f.rasterDuration.inMicroseconds],
    'work': [
      for (final f in frames)
        f.timestampInMicroseconds(ui.FramePhase.rasterFinish) -
            f.timestampInMicroseconds(ui.FramePhase.buildStart),
    ],
    'span': [for (final f in frames) f.totalSpan.inMicroseconds],
    'ui': [for (final f in frames) f.buildDuration.inMicroseconds],
    'vsync': [
      for (final f in frames)
        f.timestampInMicroseconds(ui.FramePhase.vsyncStart),
    ],
  });
}
