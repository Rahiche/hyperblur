"""Fail on incomplete pairings, overlapping sources, missing timing trials or inconsistent controls."""
from shared import *
def check():
 manifest=read('manifest.csv')
 assert len(manifest)==330
 assert [int(r['DIV2K']) for r in manifest]==random.Random(431706).sample(range(1,801),330)
 for k in ('DIV2K','jpeg_sha256','source_sha256'):assert len({r[k] for r in manifest})==330
 for i,r in enumerate(manifest):assert int(r['index'])==i and (r['split']=='cal')==(i<30)
 assert max(float(r['max_error']) for r in read('referencecheck.csv'))<1e-8
 if Path('validated.json').exists():
  vals=json.loads(Path('validated.json').read_text())
  assert len(vals)==10 and max(r['max'] for r in vals)<2e-5
 assert '330/330' in Path('hbcheck.txt').read_text()
 lines=[]
 for stage in ['cal','test','solo','balanced']:
  obj=json.loads(Path(stage+'.json').read_text())
  rows=read(stage+'.csv')
  if stage=='test':assert obj['spec']==json.loads(Path('selection.json').read_text())
  expected={(i,m,int(s),n) for i in obj['indices'] for m,spec in obj['spec'].items() for s,names in spec.items() for n in names}
  by={(int(r['i']),r['mode'],int(r['sigma']),r['name']):r for r in rows}
  assert expected==by.keys() and len(by)==len(rows)
  assert obj['indices']==dict(cal=list(range(30)),test=list(range(30,330)),solo=list(range(30,330,20)),balanced=list(range(30,330,5)))[stage]
  for k,r in by.items():
   tt=[float(r['t'+str(j)]) for j in range(obj['reps'])]
   assert abs(float(r['ms'])-st.median(tt))<=.00011 and min(tt)>0
   assert all(0<=float(r[k])<=255 for k in ('psnr','p99','edge_rmse','max'))
   if k[-1]=='o':
    ref=by[(k[0],k[1],k[2],'h32')]
    assert all(r[key]==ref[key] for key in ('psnr','p99','max','edge_rmse'))
  lines.append(f"{stage}   {len(rows)} complete image/method/sigma records and {obj['reps']*len(rows)} positive timings")
 info='\n'.join(lines)+'\nAll checks passed.\n'
 print(info,end='');Path('integrity.txt').write_text(info)
if __name__=='__main__':check()
