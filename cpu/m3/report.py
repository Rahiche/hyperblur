from pathlib import Path
import json, statistics as st, csv
def core(w):
 rows={}
 for group in ('fast','medium','slow','multi'):
  f=Path(f'core-{w}-{group}.json')
  if f.exists():
   for k,r in json.loads(f.read_text()).items():
    if r['ms']:rows[k+('-GCD' if group=='multi' else '')]=r
 f=Path(f'im-{w}.json')
 if f.exists():
  im=json.loads(f.read_text());im['edge']=[im['edge']];rows['MagickWand']=im
 return rows
with open('comparison.csv','w') as fp:
 writer=csv.writer(fp)
 writer.writerow(['width','method','runs','median_ms','x_sparse','x_dense','CPU_ms_over_wall_ms','10_90_px','mean_dB','interior_dB','sample_peak','photo1_dB','photo2_dB','ui_dB','ui_shift_dB'])
 for w in [3840,1920]:
  rows=core(w)
  if 'HB-sparse' not in rows:continue
  def m(k):return st.median(rows[k]['ms'])
  for k in sorted(rows,key=m):
   r=rows[k];q=r['quality'];es=r['edge']
   row=[w,k,len(r['ms']),round(m(k),4),round(m(k)/m('HB-sparse'),3),round(m(k)/m('HB-dense'),3),round(st.median(r['cpu'])/m(k),2),'/'.join(map(str,es)),round(st.mean(a[0] for a in q),2),round(st.mean(a[1] for a in q),2),max(a[2] for a in q)]+[round(a[0],2) for a in q]
   writer.writerow(row);print(*row)
if Path('jpeg.json').exists():
 results=json.loads(Path('jpeg.json').read_text())
 with open('jpeg.csv','w') as fp:
  writer=csv.writer(fp);writer.writerow(['method','n','total_ms','decode_ms','filter_and_pack_ms','encode_ms','mean_dB','speedup_vs_HB'])
  m=st.median(x[0] for x in results['HB-dense']['times'])
  for k,r in results.items():
   samples=r['times'];row=[k,len(samples)]+[round(st.median(t),4) for t in zip(*samples)]+[round(st.mean(r['psnr']),2),round(m/st.median(x[0] for x in samples),3)]
   writer.writerow(row);print(*row)
with open('tuned.csv','w') as fp:
 writer=csv.writer(fp)
 writer.writerow(['width','OpenCV_workers','method','runs','median_ms','x_sparse','x_dense','CPU_ms_over_wall_ms','10_90_px','mean_dB','interior_dB','sample_peak','photo1_dB','photo2_dB','ui_dB','ui_shift_dB','run1_ms','run2_ms','run3_ms'])
 for w in [3840,1920]:
  for variant in ['','-gcd']:
   f=Path(f'guard{variant}-{w}.json')
   if not f.is_file():continue
   rows=json.loads(f.read_text())
   def mm(k):return st.median(rows[k]['ms'])
   for k in sorted(rows,key=mm):
    r=rows[k];q=r['quality'];es=r['edge'];x=r['ms']
    row=[w,'GCD' if variant else 'off',k,len(r['ms']),round(mm(k),4),round(mm(k)/mm('HB-sparse'),3),round(mm(k)/mm('HB-dense'),3),round(st.median(r['cpu'])/mm(k),2),'/'.join(map(str,es)),round(st.mean(a[0] for a in q),2),round(st.mean(a[1] for a in q),2),max(a[2] for a in q)]+[round(a[0],2) for a in q]+[round(st.median(x[i:i+20]),4) for i in (0,20,40)]
    writer.writerow(row);print(*row)
