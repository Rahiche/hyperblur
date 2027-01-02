"""Pool measurements without inventing intervals between groups."""
import csv
import sys
from collections import defaultdict
from summarize import summarize

groups = defaultdict(lambda: defaultdict(list))
for path in sys.argv[1:]:
    with open(path) as handle:
        for r in csv.DictReader(handle):
            groups[int(r["levels"]),r["filter"]][path,r["segment"]].append(r)

for i,((levels,name),blocks) in enumerate(sorted(groups.items())):
    row = dict(levels=levels, method=name, blocks=len(blocks), **summarize(blocks.values()))
    if i == 0:
        writer = csv.DictWriter(sys.stdout, fieldnames=list(row),lineterminator='\n')
        writer.writeheader()
    writer.writerow(row)
