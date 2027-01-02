"""Build legible comparison tables from raw summary and paired results."""
from shared import *
from html import escape
from score import base
def index(stage):
 sums={(r['mode'],int(r['target']),r['method']):r for r in read(stage+'_summary.csv')}
 pairs={(r['mode'],int(r['target']),r['a'],r['b']):r for r in read(stage+'_pairs.csv')}
 return sums,pairs
def f(r,col,d=2):return f'{float(r[col]):.{d}f}'
def show(r):return f(r,'ms')+' / '+f(r,'psnr')
def build():
 chosen=read('choices.csv')
 cal,calpairs=index('cal')
 main,pairs=index('test')
 solo,solopairs=index('solo')
 bal,balpairs=index('balanced')
 panels=[];results=[]
 def panel(title,mode,role,dec=1,stage='test',cvrole='cv_closest'):
  data,pp={'test':(main,pairs),'balanced':(bal,balpairs),'solo':(solo,solopairs)}[stage]
  rows=[]
  for s in sigmas:
   if stage=='solo' and s not in (16,64):continue
   if role=='project' and s!=64:continue
   suffix=str(base[s]//2)
   chs=[r for r in chosen if r['mode']==mode and int(r['dec'])==dec and int(r['target'])==s]
   ch=next(r for r in chs if r[role if role in ('default','tuned') else 'tuned']=='1')
   b=ch['bl']
   h,c=ch['h'],ch.get(cvrole,'')
   if role in ('fine','project'):
    pre='1.' if mode=='jpeg' else ''
    h='f'+pre+suffix if role=='fine' else 'o'
    c='q'+pre+suffix if role=='fine' else 'q32'
    if role=='project':c=''
    if cvrole=='best':
     available=[n for (mm,ss,hh,n),pr in calpairs.items() if mm==mode and ss==s and hh==h and n!=b and pr['match']=='1']
     if available:
      fastest=min(available,key=lambda n:float(cal[mode,s,n]['ms']))
      # Keep a fixed-grid fallback if a new machine has no test data for this configuration.
      if (mode,s,fastest) in data:c=fastest
   A=data[mode,s,h]
   row=[s,h,show(A)]
   for name in (c,b):
    if not name:
     row.extend(['—','—','—','—']);continue
    B=data[mode,s,name]
    p=pp[mode,s,h,name];q=calpairs[mode,s,'h32' if h=='o' else h,name]
    matched=p['match']=='1' and q['match']=='1'
    label='yes' if matched else ('held only' if p['match']=='1' else 'no')
    ratio=f(p,'speed')+'×'
    row.extend([name,show(B),ratio,label])
    results.append(dict(section=title,stage=stage,mode=mode,target=s,hb=h,other=name,
     hb_ms=A['ms'],other_ms=B['ms'],hb_psnr=A['psnr'],other_psnr=B['psnr'],
     cal_match=q['match'],holdout_match=p['match'],both=int(matched),count=A['count'],
     **{k:p[k] for k in ['speed','ci_low','ci_high','faster','db','abs_db90','n_within_05','n_worse_15','p99_gap','edge_gap','a_pass','b_pass']}))
   rows.append(row)
  panels.append((title,rows))
 panel('Fine HyperBlur vs fastest calibration match on decoded bytes','u8','fine',cvrole='best')
 panel('Fine HyperBlur vs fastest calibration match on full-decode JPEG','jpeg','fine',cvrole='best')
 panel('Matched-grid controls on decoded bytes','u8','fine')
 panel('Fastest calibrated HyperBlur near Blender on decoded bytes','u8','tuned')
 panel('Original-grid family vs closest OpenCV on decoded bytes','u8','default')
 panel('Original-grid family vs fastest OpenCV on decoded bytes','u8','default',cvrole='cv_fast')
 panel('Original-grid family on float pixels','float','default')
 panel('Calibrated HyperBlur on float pixels','float','tuned')
 panel('Full-decode JPEG with the finer grid','jpeg','fine')
 panel('Full-decode JPEG with the original-grid family','jpeg','default')
 panel('Full-decode JPEG vs fastest OpenCV','jpeg','default',cvrole='cv_fast')
 panel('One-eighth JPEG decode vs closest OpenCV','jpeg','default',8)
 panel('One-eighth JPEG decode vs fastest OpenCV','jpeg','default',8,cvrole='cv_fast')
 panel('Native conversion control on decoded bytes, 60 images','u8','fine',stage='balanced')
 panel('Native conversion control on full-decode JPEG, 60 images','jpeg','fine',stage='balanced')
 panel('Direct project pipeline and native conversion, 60 images','u8','project',stage='balanced')
 panel('One worker on decoded bytes, 15 images','u8','fine',stage='solo')
 panel('One worker on full-decode JPEG, 15 images','jpeg','fine',stage='solo')
 panel('One worker on reduced JPEG, 15 images','jpeg','default',8,stage='solo',cvrole='cv_fast')
 write('comparisons.csv',results)
 write('headline.csv',[r for r in results if r['section'].startswith('Fine HyperBlur vs fastest calibration match')])
 cols=['σ','HB','ms / dB','CV','ms / dB','CV÷HB','Match','Blender','ms / dB','B÷HB','Match']
 lead='Each cell pairs median milliseconds with median PSNR in dB. Ratios are median per-image time ratios. Above 1× favors HyperBlur. Only a green “yes” passes the quality checks in both calibration and evaluation. “Held only” passed evaluation alone. Comparisons labeled “no” show the price of a quality difference. All methods use one CPU thread. The main experiment had four requests in flight.'
 key='The names h and f indicate dense HyperBlur with 3σ and 4σ support. The number is the grid step. o calls the original project directly. b uses Blender 5.4 CPU loops. OpenCV q preserves float precision through enlargement, c and m use direct or repeated area reduction, l enlarges with padding, r runs three-channel JPEG, and v enlarges float without padding. For JPEG the first number indicates the decoder divisor. See METHODS.md for details and comparisons.csv for confidence intervals and quality sensitivity.'
 html=['''<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>HyperBlur speed and fidelity</title><style>
 body{background:#f7f8fa;color:#152336;font:16px/1.5 system-ui,sans-serif;max-width:1150px;margin:30px auto;padding:0 18px} h1{font-size:34px;letter-spacing:-1px;margin:8px 0}p{max-width:990px}h2{font-size:18px;margin:25px 0 9px} section{break-inside:avoid;overflow:auto}table{border-spacing:0;width:100%;font-size:14px;font-variant-numeric:tabular-nums;white-space:nowrap}th,td{padding:8px;text-align:right;border-bottom:1px solid #d8dee5}tr{background:#fff}th{color:#48546a;background:#edf0f4;font-size:12px}td:nth-child(3){background:#ecf5ff;font-weight:650}td.yes{color:#006443;background:#e0f8ea;font-weight:650}td.no{color:#8a5723;background:#fff4e6}small{font-size:13px;color:#506076}.label{letter-spacing:.12em;font-size:12px;color:#135991;font-weight:700}@media print{body{margin:0;padding:0}th,td{font-size:10px;padding:5px}}</style><body><div class="label">300 HELD-OUT DIV2K IMAGES · 1,344 × 864 · CPU ONLY</div>
 <h1>HyperBlur speed and fidelity</h1>''','<p>'+escape(lead)+'</p><small>'+escape(key)+'</small>']
 md=['# Speed and fidelity',lead,key]
 for title,rows in panels:
  html.append('<section><h2>'+escape(title)+'</h2><table><thead><tr>'+''.join('<th>'+c+'</th>' for c in cols)+'</tr></thead><tbody>')
  block=['| '+' | '.join(cols)+' |','|'+'---:|'*len(cols)]
  for row in rows:
   html.append('<tr>'+''.join('<td class="'+('yes' if c=='yes' else 'no' if c in ('no','held only') else '')+'">'+escape(str(c))+'</td>' for c in row)+'</tr>')
   block.append('| '+' | '.join(map(str,row))+' |')
  html.append('</tbody></table></section>');md.extend(['## '+title,'\n'.join(block)])
 Path('results.html').write_text('\n'.join(html+['</body></html>']))
 Path('tables.md').write_text('\n\n'.join(md)+'\n')
if __name__=='__main__':build()
