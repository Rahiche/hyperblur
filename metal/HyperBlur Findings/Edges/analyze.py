import csv,sys,statistics
r=list(csv.DictReader(open(sys.argv[1] if len(sys.argv)>1 else 'widths.csv')))
for label,rows in [('all',r),('32',[a for a in r if float(a['strength'])==32])]:
 diffs=[abs(float(a['percent_difference'])) for a in rows]
 print(label,len(rows),'obs.',len(set(x['strength'] for x in rows)),'strengths')
 print('absolute width difference, median and worst (%)',round(statistics.median(diffs),3),round(max(diffs),3))
 for key in ['hyper_px','mps_px','hyper_midpoint_error','mps_midpoint_error']:
  x=[float(a[key]) for a in rows]
  print(key,'min/median/max',*[round(k,3) for k in [min(x),statistics.median(x),max(x)]])
