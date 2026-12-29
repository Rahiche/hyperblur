"""Write a vector chart of the measured stripe-phase means using only the standard library."""
import csv
from collections import defaultdict
from pathlib import Path
from xml.sax.saxutils import escape

base = Path(__file__).resolve().parent
rows = defaultdict(list)
with (base / 'stripes.csv').open() as source:
    for row in csv.DictReader(source):
        series = rows[row['algorithm']]
        assert len(series) == int(row['phase'])
        series.append(float(row['mean_red']))
assert len(rows) == 6 and all(len(v) == 32 for v in rows.values())
for name, values in rows.items():
    if 'BN-RC' not in name and 'FP32' not in name:
        assert values == [8.] * 32
assert rows['FP32 reference'] == [7.96875] * 32

plot = ['<svg xmlns="http://www.w3.org/2000/svg" width="1000" height="482" viewBox="0 0 1000 482" role="img" aria-labelledby="title desc">',
        '<title id="title">When thin lines disappear</title>',
        '<desc id="desc">At offsets 0, 1, 30 and 31 the two static sparse methods return zero. Dense, box-chain and MPS outputs stay at eight.</desc>',
        '<rect width="1000" height="482" fill="#ffffff"/>',
        '<g font-family="Helvetica Neue, Helvetica, Arial, sans-serif">']


def label(x, y, s, size=15, weight=400, fill='#475569', anchor='start'):
    plot.append(f'<text x="{x}" y="{y}" fill="{fill}" font-weight="{weight}" font-size="{size}" text-anchor="{anchor}">{escape(s)}</text>')


def line(x1, y1, x2, y2, color, w=1, dash=''):
    attr = f' stroke-dasharray="{dash}"' if dash else ''
    plot.append(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{color}" stroke-width="{w}"{attr}/>')


def point(i, y):
    return (67 + 28.5*i, 397 - 10.4*y)


navy, orange, blue = '#152d42', '#c04016', '#116bb0'
label(35, 39, 'Moving the same white lines changes the average brightness', 26, 700, navy)
label(35, 68, 'Apple M3   /   3840 × 2160   /   σ = 64 px   /   One white column every 32 pixels on black', 17)
for x, name, color, dash in [(36, 'Static BN-RC4', orange, ''), (235, 'Static BN-RC8', blue, '7 4'), (432, 'Dense HyperBlur, box chain and MPS all equal 8', navy, '3 4')]:
    line(x, 99, x+36, 99, color, 3, dash)
    label(x+45, 104, name, 16, 600, color)
label(35, 128, "Mean red value (0–255)", 15, 500)
for y in range(0, 25, 4):
    py = point(0, y)[1]
    label(55, py+5, str(y), anchor='end')
    line(67, py, 950.5, py, '#d7e1eb')
for i in [0, 1, *range(3, 30, 2), 30, 31]:
    x = point(i, 0)[0]
    label(x, 423, str(i), anchor='middle')
line(*point(0,8), *point(31,8), navy, 2.5, '3 4')
for key, color, dashed in [('BN-RC4', orange, ''), ('BN-RC8', blue, '7 4')]:
    values = next(v for k,v in rows.items() if key in k)
    coords = [point(i,y) for i,y in enumerate(values)]
    points = ' '.join(f'{x:.2f},{y:.2f}' for x,y in coords)
    plot.append(f'<polyline points="{points}" fill="none" stroke="{color}" stroke-width="2.6" stroke-dasharray="{dashed or "none"}" stroke-linejoin="round"/>')
    for x,y in coords:
        if dashed:
            plot.append(f'<circle cx="{x}" cy="{y}" r="2.5" fill="{color}"/>')
        else:
            plot.append(f'<circle cx="{x}" cy="{y}" r="4.4" stroke="{color}" stroke-width="1.7" fill="white"/>')
label(501, 456, 'Horizontal offset of the stripe pattern (pixels)', 16, 500, navy, 'middle')
plot.append('</g></svg>')
(base / 'stripes.svg').write_text('\n'.join(plot) + '\n')
