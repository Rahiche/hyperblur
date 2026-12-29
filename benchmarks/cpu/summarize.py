"""Summarize CPU raw CSV files. No third-party dependencies."""
import csv
from collections import defaultdict
from pathlib import Path
from statistics import median, mean

folder = Path(__file__).resolve().parent


def read(name):
    with (folder / name).open() as file:
        return list(csv.DictReader(file))


timings = defaultdict(lambda: defaultdict(list))
for row in read('timing.csv'):
    timings[int(row['width']), row['method']][row['run']].append(float(row['ms']))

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
    assert len(rows) == 4
    print(width, method, f"{mean(float(r['psnr_db']) for r in rows):.3f}",
          f"{max(float(r['peak_sampled']) for r in rows):.3f}",
          max(int(r['max_adjacent']) for r in rows),
          f"{mean(float(r['rms_vs_comp_cubic']) for r in rows):.4f}",
          max(int(r['peak_vs_comp_cubic']) for r in rows))
