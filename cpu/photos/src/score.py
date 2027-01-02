"""Select configurations on 30 distinct calibration sources. Evaluate frozen choices separately."""
from shared import *
from view import grouping
base={16:8,32:16,48:16,64:32,96:32}
def med(a):return float(np.median(a))
def nums(rows,col):return np.array([float(r[col]) for r in rows])
def metrics(rows,edge,s):
 a=nums(rows,'ms')
 scans=np.r_[nums(edge,'x'),nums(edge,'y')]
 assert len(scans)==16
 rel=np.abs(scans/s-1)
 return dict(count=len(a),ms=med(a),q10_ms=np.quantile(a,.1),q90_ms=np.quantile(a,.9),
             psnr=med(nums(rows,'psnr')),psnr10=np.quantile(nums(rows,'psnr'),.1),
             p99=med(nums(rows,'p99')),worst=nums(rows,'max').max(),edge_rmse=med(nums(rows,'edge_rmse')),
             sigma=med(scans),width_mean_pct=100*rel.mean(),width_max_pct=100*rel.max(),
             width_ok=int(rel.mean()<=.03 and rel.max()<=.05),
             **{k:med(nums(rows,k)) if rows[0][k] else '' for k in ['decode','kernel','encode']})
def compare(a,b,width_ok):
 assert [r['i'] for r in a]==[r['i'] for r in b]
 dt=nums(b,'ms')/nums(a,'ms')
 db=nums(a,'psnr')-nums(b,'psnr')
 p99=nums(a,'p99')-nums(b,'p99')
 edge=nums(a,'edge_rmse')-nums(b,'edge_rmse')
 def allows(db,p99,edge):
  return width_ok and med(db)>=-.5 and np.quantile(db,.1)>=-1.5 and med(p99)<=.25 and med(edge)<=.25
 return dict(speed=med(dt),ratio10=np.quantile(dt,.1),ratio90=np.quantile(dt,.9),faster=int((dt>1).sum()),
    db=med(db),db_p10=np.quantile(db,.1),db_p90=np.quantile(db,.9),abs_db90=np.quantile(abs(db),.90),
    n_within_05=int((abs(db)<=.5).sum()),n_within_10=int((abs(db)<=1).sum()),
    n_worse_15=int((db < -1.5).sum()),n_better_15=int((db > 1.5).sum()),
    p99_gap=med(abs(p99)),edge_gap=med(abs(edge)),
    match=int(width_ok and med(abs(p99))<=.25 and med(abs(edge))<=.25 and abs(med(db))<=.5 and np.quantile(abs(db),.9)<=1.5),
    a_pass=int(allows(db,p99,edge)),b_pass=int(allows(-db,-p99,-edge)))
def short(r):
 return {k:(round(float(v),5) if isinstance(v,(float,np.floating)) else v) for k,v in r.items()}
def analyze(stage):
 edge=grouping('edges')
 summaries=[];comparisons=[];spec={};choices=[]
 data=grouping(stage)
 for (m,s),methods in sorted(data.items()):
  info={}
  for n,rows in sorted(methods.items()):
   info[n]=metrics(rows,edge[(m,s)]['h32' if n=='o' else n],s)
   summaries.append(short(dict(mode=m,target=s,method=n,**info[n])))
  def fast(n):return info[n]['ms']
  def quality(n):return info[n]['psnr']
  def valid(n):return info[n]['width_ok']
  selected=set()
  for dec in ([1,8] if m=='jpeg' else [1]):
   names=[n for n in methods if m!='jpeg' or int(n[1])==dec]
   bl=next((n for n in names if n[0]=='b'),None)
   hs=sorted(n for n in names if n[0] in 'hfo')
   cs=sorted(n for n in names if n not in hs and n!=bl)
   cp={}
   for a in hs+cs:
    for b in ([bl] if bl else [])+ (cs if a in hs else []):
     cp[a,b]=compare(methods[a],methods[b],valid(a) and valid(b))
     row=dict(mode=m,target=s,dec=dec,a=a,b=b,**cp[a,b])
     if stage!='cal':
      d=nums(methods[b],'ms')/nums(methods[a],'ms')
      boot=np.random.default_rng(651079).choice(d,(4000,len(d)),replace=True)
      row['ci_low'],row['ci_high']=np.quantile(np.median(boot,axis=1),[.025,.975])
     comparisons.append(short(row))
   if stage!='cal':continue
   default=('h'+str(dec)+'.' if m=='jpeg' else 'h')+str(base[s])
   def choose(pool,target):
    # Prefer fastest matched. Then fastest meeting the one-sided rule. Otherwise highest median PSNR.
    match=[x for x in pool if cp[x,target]['match']]
    passes=[x for x in pool if cp[x,target]['a_pass']]
    return min(match or passes,key=fast) if match or passes else max(pool,key=quality)
   ht=choose(hs,bl) if bl else default
   if bl:selected.update([bl,choose(cs,bl)])
   for h in dict.fromkeys([ht,default]):
    match=[c for c in cs if cp[h,c]['match']]
    passes=[c for c in cs if cp[h,c]['b_pass']]
    cfast=min([c for c in cs if valid(c)] or cs,key=fast)
    nearest=min(cs,key=lambda c:abs(cp[h,c]['db']))
    cm=min(match,key=fast) if match else nearest
    passc=min(passes,key=fast) if passes else max(cs,key=quality)
    selected.update([h,cfast,cm,passc])
    choices.append(dict(mode=m,target=s,dec=dec,h=h,tuned=int(h==ht),default=int(h==default),bl=bl or '',
             cv_closest=cm,match=int(bool(match)),cv_sufficient=passc,cv_fast=cfast,cv_bl=choose(cs,bl) if bl else ''))
   # Fixed higher-accuracy controls across all sigmas, regardless of the fastest calibration choice.
   if m=='u8':selected.update(['f'+str(base[s]//2),'q'+str(base[s]//2),'q'+str(base[s])])
   if m=='float':selected.add('f'+str(base[s]//2))
   if m=='jpeg' and dec==1:selected.update(['q1.'+str(base[s]//2),'f1.'+str(base[s]//2)])
   if m=='jpeg' and dec==8:selected.update([c+'8.'+str(k) for c in ('c','r') for k in [8,16] if k<=base[s]])
   status(m,s,dec,'HB',ht,round(quality(ht),2),'B',round(quality(bl),2) if bl else '-', 'C',[n for n in sorted(selected) if n in cs])
  spec.setdefault(m,{})[str(s)]=sorted(selected)
 write(stage+'_summary.csv',summaries);write(stage+'_pairs.csv',comparisons)
 if stage=='cal':
  write('choices.csv',choices)
  Path('selection.json').write_text(json.dumps(spec,indent=1))
if __name__=='__main__':analyze(sys.argv[1])
