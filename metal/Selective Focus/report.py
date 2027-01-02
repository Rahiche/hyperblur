from pathlib import Path
from collections import defaultdict
import csv,json
root=Path(__file__).resolve().parent
out=defaultdict(list)
for run in ('survey','confirm'):
    file=root/f'Results/{run}-summary.csv'
    if not file.exists():continue
    for r in csv.DictReader(file.open()):
        if r['method']=='Core Image' and run=='survey':key=f"{run}-{r['width']}-ci"
        else:key=f"{run}-{r['width']}-{r['n']}"
        out[key].append(r)
page=(root/'report-template.html').read_text().replace('/*ROWS*/{}',json.dumps(out))
(root/'Results.html').write_text(page)
