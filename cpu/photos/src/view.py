from shared import *
from collections import defaultdict
def grouping(fn):
 g=defaultdict(lambda: defaultdict(list))
 for r in read(fn+'.csv'):g[(r['mode'],int(r['sigma']))][r['name']].append(r)
 return g
if __name__=='__main__':
 for k,names in sorted(grouping(sys.argv[1]).items()):
  status(*k,' '.join('%s:%.2f/%.2f/%.2f/%.2f'%(n,*[st.median(float(r[x]) for r in rows) for x in ['ms','psnr','p99','edge_rmse']]) for n,rows in sorted(names.items())))
