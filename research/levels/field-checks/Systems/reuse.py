"""Full minus construction estimates the extra price of querying four fields.
No direct decode measurement. Use only as an experiment design aid."""
import csv
with open('comparisons.csv') as f:
    records=[r for r in csv.DictReader(f) if (r['case']=='matched' and r['baseline']=='sixShared') or r['case']=='half']
for a in records:
    if a['stage']!='full': continue
    b=next(r for r in records if all(r[k]==a[k] for k in ['width','grid','baseline']) and r['stage']=='build')
    d=float(a['paired'])
    construction=float(b['paired'])
    incremental=construction-d
    cutoff=construction/incremental if incremental>0 else float('inf')
    print(a['width'],a['grid'],a['baseline'],'build saving, full saving, inferred penalty, queries to tie',*(round(x,4) for x in [construction,d,incremental,cutoff]))
