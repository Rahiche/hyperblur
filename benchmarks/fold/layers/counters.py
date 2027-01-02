"""Read the two GB/s channels from an xctrace export, retaining 100ms bins."""
import csv
import datetime
import sys
import xml.etree.ElementTree as ET
from collections import defaultdict
from pathlib import Path

root = Path(sys.argv[1])
start = datetime.datetime.fromisoformat(
    ET.parse(root/"toc.xml").findtext(".//start-date").replace("Z", "+00:00")
).timestamp()
channels = {}
for row in ET.parse(root/"gpu-counter-info.xml").iter("row"):
    if row[2].text in ("GPU Read Bandwidth","GPU Write Bandwidth"):
        channels[int(row[1].text)] = int("Write" in row[2].text)
if set(channels.values()) != {0,1}:
    raise ValueError("Missing bandwidth channels")
blocks = {}
with open(root/"session.log") as f:
    for r in csv.reader(f):
        if r and r[0]=="frame":
            key = int(r[1])
            if key not in blocks:
                blocks[key] = [r[2],float(r[4])-start,None]
            blocks[key][2] = float(r[4])-start
# xctrace deduplicates element values by ID. Convert in bounded XML chunks.
refs = {}
bins = defaultdict(lambda:[0,0.,0,0.])
def value(node):
    if "ref" in node.attrib:
        return refs[node.attrib["ref"]]
    x = float(node.text)
    refs[node.attrib["id"]] = x
    return x

def process(rows):
    for r in ET.fromstring(b"<rows>"+b"".join(rows)+b"</rows>"):
        timestamp = int(value(r[0]))
        counter = int(value(r[1]))
        v = value(r[2])
        if counter in channels:
            i = channels[counter]*2
            a = bins[timestamp//100000000]
            a[i] += 1
            a[i+1] += v

chunk=[]
with open(root/"gpu-counter-value.xml","rb") as f:
    for line in f:
        idx=line.find(b"<row>")
        if idx<0: continue
        chunk.append(line[idx:line.rfind(b"</row>")+6])
        if len(chunk)==3000:
            process(chunk)
            chunk=[]
process(chunk)
with open(root/"bandwidth.csv","w") as out:
    w=csv.writer(out)
    w.writerow(["traceSec","block","method","samples","readGBs","writeGBs"])
    for b,(n,v,m,z) in sorted(bins.items()):
        if n!=m or n<=0:
            raise ValueError("counter pairing")
        # Keep only bins at least 600ms away from either side of a change.
        block,method=next(((j,k) for j,(k,lo,hi) in blocks.items()
                           if lo+.6<=b/10 and (b+1)/10<=hi-.6),(-1,"excluded"))
        w.writerow([b/10,block,method,n,round(v/n,6),round(z/n,6)])
