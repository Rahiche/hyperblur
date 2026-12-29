"""Verify the proposed quadrature and recompute the benchmark tables (Python 3.10+)."""
import csv
import json
import math
from pathlib import Path
from statistics import median, mean

DATA = Path(__file__).resolve().parent / 'results/comparisons'


def footprint(i, phase):
    reverse = int(f'{i:04b}'[::-1], 2)
    return reverse ^ (15 if i.bit_count() % 2 else 0) ^ phase


def check_rule(rule=footprint):
    points = set()
    for phase in range(16):
        columns = [rule(i, phase) for i in range(16)]
        assert sorted(columns) == list(range(16))
        tile = {(2*j+x, 2*i+y) for i, j in enumerate(columns)
                for x in range(2) for y in range(2)}
        assert len(tile) == 64 and not tile & points
        points |= tile
        for a in range(4):
            for b in range(4-a):
                sparse = sum(x**a*y**b for x, y in tile)
                dense = sum(x**a for x in range(32))*sum(y**b for y in range(32))
                assert sparse*16 == dense
    assert len(points) == 1024
    print("All 16 phases partition the tile and integrate all monomials of degree <= 3.")


def gpu(path, timings=True):
    samples, quality, errors, lines = {}, {}, {}, {}
    rows = path.read_text().splitlines()
    assert rows[-1] == 'BENCH_COMPLETE'
    for line in rows:
        words = line.split()
        if not words:
            continue
        if words[0] == 'samples_ms':
            vals = list(map(float, words[3:]))
            assert len(vals) == 60 and all(t > 0 for t in vals)
            samples[tuple(words[1:3])] = (median(vals), sorted(vals)[56])
        if words[0] == 'timing_ms':
            actual = samples[tuple(words[1:3])]
            for a, b in zip(actual, (words[4], words[6])):
                assert abs(a - float(b)) < 2e-6
        if words[0] == 'psnr':
            quality.setdefault(words[1], []).append(float(words[3]))
            if len(words) > 4:
                errors.setdefault(words[1], []).append(255*float(words[5]))
        if words[0] == 'stripe':
            lines.setdefault(words[1], []).append(float(words[3]))
    for vals in quality.values():
        assert len(vals) == (4 if timings else 2)
    for name, vals in lines.items():
        assert len(vals) == 32
        print(f'L4 vertical {name:16} {min(vals):.2f}..{max(vals):.2f}')
    return samples, quality, errors


def native(paths):
    runs = [gpu(p) for p in paths]
    _, photos, errors = gpu(DATA/'photos.txt', False)
    print(paths[0].stem, "full p50 [range] p95 | field p50 | synthetic mean/min PSNR | photos | worst 8-bit error")
    for method, stage in runs[0][0]:
        if stage != 'full':
            continue
        times = [s[method, stage][0] for s, _, _ in runs]
        p95 = median(s[method, stage][1] for s, _, _ in runs)
        field = median(s.get((method, 'prepass'), [math.nan])[0] for s, _, _ in runs)
        quality = [v for _, q, _ in runs for v in q.get(method, [])]
        info = f'{mean(quality):.2f}/{min(quality):.2f}' if quality else ''
        if len(runs) > 1 and quality:
            peak = max(errors[method] + [v for _, _, e in runs for v in e[method]])
            info += ' ' + ' '.join(f'{v:.2f}' for v in photos[method]) + f' peak {peak:.2f}'
            if method == 'guarded':
                assert min(quality+photos[method]) >= 40 and peak < 8
        print(f'{method:16} {median(times):.3f} [{min(times):.3f}–{max(times):.3f}] {p95:.3f} | {field:.3f} | {info}')


def stripes():
    with (DATA/'metal_stripes.csv').open() as stream:
        rows = list(csv.DictReader(stream))
    for method in dict.fromkeys(r['method'] for r in rows):
        report = []
        for kind in range(1, 6):
            group = [r for r in rows if r['method'] == method and int(r['direction']) == kind]
            assert len(group) == (1 if kind == 5 else 32)
            lo = min(float(r['min_red']) for r in group)
            hi = max(float(r['max_red']) for r in group)
            report.append(f'{lo:g}..{hi:g}')
            if method == 'guarded':
                goal = [8, 8, 8, 64, 255][kind-1]
                assert lo >= goal - 2 and hi <= goal + 2
        print(f'{method:16} interior pixel ranges', *report)


def flutter():
    rows = [json.loads(line) for line in (DATA/'flutter_m3.jsonl').read_text().splitlines()]
    assert len({(r['cards'],r['overlap'],r['mode']) for r in rows}) == 44
    print('Flutter stages in ms. Median, p95, p99')
    for row in sorted(rows, key=lambda r: (r['overlap'], r['cards'], r['mode'])):
        def stats(tag):
            vals = sorted(row[tag])
            assert len(vals) == 90
            return '/'.join(f'{t/1000:.4f}' for t in (median(vals), vals[85], vals[89]))
        print(f"{row['cards']:2}{'+' if row['overlap'] else ' '} {row['mode']:13} UI {stats('uiUs')} raster {stats('rasterUs')}")


if __name__ == '__main__':
    check_rule()
    native([DATA/f'm3-{i}.txt' for i in (1, 2, 3)])
    native([DATA/'l4.txt'])
    stripes()
    flutter()
