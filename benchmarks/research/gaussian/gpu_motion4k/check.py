import csv
import sys
from collections import defaultdict

import numpy as np

for name in sys.argv[1:]:
    with open(name) as f:
        rows = list(csv.DictReader(f))
    if not rows:
        continue
    if "strength10_90" in rows[0]:
        keys = "strength10_90 center_shift step_peak line_peak edge_peak"
    elif "psnr" in rows[0]:
        keys = "psnr err_rms peak border_rms border_peak inner_rms inner_peak bias"
    else:
        keys = "rms peak delta_rms delta_peak block_delta_peak"
    print(name, keys)
    data = defaultdict(list)
    for r in rows:
        data[r["method"]].append([float(r[k]) for k in keys.split()])
    for k, v in data.items():
        a = np.array(v)
        z = np.abs(a).max(0)
        if "psnr" in keys:
            z[0] = a[:, 0].min()
        if "strength" in keys:
            print("min", a[:, 0].min(), end=" ")
        print(f"{k:11}", " ".join(f"{x:6.3f}" for x in z))
