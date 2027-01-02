from bisect import bisect_left
from collections import Counter
import json,sys,statistics as st
d=json.load(open('build/weave/'+sys.argv[1]+'/data.json'))
c=sorted([[x+64050437266 for x in row] for row in d['metal']])
print(len(c),c[:4],c[-3:])
print(d['rows'][0]['buildStart'][:4])
for m in d['methods']:
    frames=[]
    for r in d['rows']:
        if r['method']==m:
            for t,w in zip(r['buildStart'],r['work']):
                i=bisect_left(c,[t]);j=bisect_left(c,[t+w+1])
                if j<len(c) and c[j][0]-t<13000:print('After raster',j,c[j][0]-t-w)
                if i<j:
                    frames.append([[x-t for x in line] for line in c[i:j]])
    print(m,Counter(map(len,frames)))
    if frames:
        print(frames[0],frames[len(frames)//2])
        print('sum,end,last,span')
        print([st.median(f) for f in zip(*[(sum(z-y for x,y,z in l),max(r[2] for r in l),l[-1][2]-l[-1][1],max(r[2] for r in l)-min(r[1] for r in l)) for l in frames])])
