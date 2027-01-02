import sys,math,csv,collections,statistics as st
for file in sys.argv[1:]:
 data=list(csv.DictReader(open(file)))
 print(file,len(data),'samples, thermal levels',collections.Counter(r['thermal'] for r in data))
 print('layers N/method   HyperBlur [p50 p95 >8.33% >16.67%]       MPS [same]            savings%    rounds won')
 for n in sorted(set(int(r['layers']) for r in data)):
  rows=[r for r in data if int(r['layers'])==n]
  h,m=[[float(r['gpu_ms']) for r in rows if r['method']==k] for k in ['HyperBlur','MPS']]
  if not h or not m:continue
  def sm(x):return f'{st.median(x):6.2f} {sorted(x)[math.ceil(.95*len(x))-1]:6.2f} {sum(v>1000/120 for v in x)/len(x)*100:5.1f} {sum(v>1000/60 for v in x)/len(x)*100:5.1f}'
  rounds=sorted(set(int(r['round'])for r in rows))
  diffs=[]
  for i in rounds:
   a,b=[[float(r['gpu_ms']) for r in rows if int(r['round'])==i and r['method']==k] for k in ['HyperBlur','MPS']]
   if a and b:diffs.append(st.median(b)-st.median(a))
  print(f'{n:3} {len(h):6}        {sm(h)}       {sm(m)}      {100*(1-st.median(h)/st.median(m)):5.1f}        {sum(d>0 for d in diffs)}/{len(diffs)}')
