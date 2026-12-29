"""Summarize CPU raw CSV files. No third-party dependencies."""
import argparse
import csv
import math
from collections import defaultdict
from pathlib import Path
from statistics import median, mean

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('platform', choices=('macos', 'linux', 'windows'), nargs='?', default='macos')
target = parser.parse_args().platform
folder = Path(__file__).resolve().parent
if target != 'macos':
    folder = folder / target


def read(name):
    with (folder / name).open() as file:
        return list(csv.DictReader(file))


scenes = (('tokyo', 'alpine') if target == 'macos' else ('gradient', 'grain')) + ('ui', 'ui_shift')
boxes = 'vimage_3box' if target == 'macos' else 'rolling_3box'
methods = {'comp_cubic', 'comp_plain', 'comp_fit', 'rev_fit', 'dense_fit', boxes}
seen = set()
timings = defaultdict(lambda: defaultdict(list))
for row in read('timing.csv'):
    width, method = int(row['width']), row['method']
    i = int(row['iteration'])
    key = width, method, row['run'], i
    assert width in (1920, 3840) and int(row['height']) == 9 * width // 16
    assert method in methods | {'comp_field', 'dense_field', 'rev_field'}
    assert row['run'] in ('1', '2', '3') and 0 <= i < 40
    assert row['scene'] == scenes[i % 4] and key not in seen
    seen.add(key)
    ms = float(row['ms'])
    assert math.isfinite(ms) and ms > 0
    timings[width, method][row['run']].append(ms)

assert len(timings) == 18
print('width method median_ms p95_ms run_medians_ms')
for (width, method), groups in sorted(timings.items()):
    assert len(groups) == 3 and all(len(g) == 40 for g in groups.values())
    med = [median(g) for g in groups.values()]
    p95 = [sorted(g)[37] for g in groups.values()]
    print(width, method, f'{median(med):.4f}', f'{median(p95):.4f}', *(f'{v:.4f}' for v in med))

quality = defaultdict(list)
for row in read('quality.csv'):
    quality[int(row['width']), row['method']].append(row)

assert len(quality) == 12
print('width method mean_PSNR_dB sampled_peak step_max mean_RMS_vs_cubic peak_vs_cubic')
for (width, method), rows in sorted(quality.items()):
    assert method in methods and len(rows) == 4
    assert {row['scene'] for row in rows} == set(scenes)
    assert all(int(row['n_ref']) == {1920: 2268, 3840: 8875}[width] for row in rows)
    if method == 'comp_fit':
        assert all(int(row['peak_vs_comp_cubic']) <= 1 for row in rows)
    print(width, method, f"{mean(float(r['psnr_db']) for r in rows):.3f}",
          f"{max(float(r['peak_sampled']) for r in rows):.3f}",
          max(int(r['max_adjacent']) for r in rows),
          f"{mean(float(r['rms_vs_comp_cubic']) for r in rows):.4f}",
          max(int(r['peak_vs_comp_cubic']) for r in rows))


masks = read('masks.csv')
patterns = {'vertical', 'horizontal', 'diagonal', 'comp_mask', 'reverse_mask'}
assert len(masks) == len(patterns)*len(methods)
assert {(r['method'], r['pattern']) for r in masks} == {(m, p) for m in methods for p in patterns}
for row in masks:
    if row['pattern'] in ('vertical', 'horizontal', 'diagonal'):
        assert int(row['min']) == int(row['max']) == 8
    if row['pattern'] == 'comp_mask' and row['method'] == 'comp_fit':
        assert int(row['min']) == int(row['max']) == 255
print('Validated timing, quality and mask samples for', target)
