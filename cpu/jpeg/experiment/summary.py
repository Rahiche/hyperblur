import csv,json,statistics as st
from pathlib import Path
from math import isclose
from collections import defaultdict,Counter
def read(name):
    with open(name) as f:return list(csv.DictReader(f))
def write(name,rows):
    with open(name,'w') as f:
        w=csv.DictWriter(f,fieldnames=rows[0]);w.writeheader()
        w.writerows([{k:(round(v,5) if isinstance(v,float) else v) for k,v in r.items()} for r in rows])
def median(rows,key='total_ms'):
    return st.median(float(r[key]) for r in rows)
def subset(rows,key,value):
    return [r for r in rows if r[key]==str(value)]
def main():
    t=read('trials.csv');q=read('quality.csv');e=read('edges.csv')
    by=defaultdict(list)
    for r in t:
        by[r['method']].append(r)
        assert isclose(sum(float(r[k]) for k in ['decode_ms','filter_and_pack_ms','encode_ms']),float(r['total_ms']))
    assert len(by)==13 and all(Counter(r['photo'] for r in v)=={'Tokyo':48,'Alpine':48} for v in by.values())
    blocks=list(range(1,7))
    medians={k:median(v) for k,v in by.items()}
    winner=min((k for k in by if k.startswith('CV')),key=medians.get)
    print('Fastest OpenCV by pooled median:',winner)
    summary=[];deltas=[]
    for k in sorted(by,key=medians.get):
        r=by[k];qq=subset(q,'method',k);ee=subset(e,'method',k)
        assert len(qq)==2 and len(ee)==16
        z=[float(a['post_px']) for a in ee]
        b=[median(subset(r,'block',i)) for i in blocks]
        v=medians[k]
        row=dict(method=k,n=len(r),total_ms=v,decode_ms=median(r,'decode_ms'),blur_incl_packing_ms=median(r,'filter_and_pack_ms'),encode_ms=median(r,'encode_ms'),
                 CPU_div_wall=median(r,'cpu_ms')/v,Tokyo_ms=median(subset(r,'photo','Tokyo')),Alpine_ms=median(subset(r,'photo','Alpine')),
                 fastest_block_ms=min(b),slowest_block_ms=max(b),
                 mean_post_dB=st.mean(float(x['full_post_dB']) for x in qq),
                 Tokyo_post_dB=float(subset(qq,'photo','Tokyo')[0]['full_post_dB']),Alpine_post_dB=float(subset(qq,'photo','Alpine')[0]['full_post_dB']),
                 mean_step_px=st.mean(z),min_step_px=min(z),max_step_px=max(z),
                 speedup_vs_CV8=medians['CV8']/v,speedup_vs_best_CV=medians[winner]/v,speedup_vs_full=medians['HB-full']/v)
        summary.append(row)
        print(k,*[round(x,4) for x in list(row.values())[2:]])
    for case in ['HB8','HB8-bgra','HB8-convert','HB4']:
        for challenger in by:
            if challenger==case:continue
            a=by[case];b=by[challenger]
            pairs=[(x,y) for x,y in zip(a,b,strict=True)]
            assert all((x['block'],x['round'],x['photo'])==(y['block'],y['round'],y['photo']) for x,y in pairs)
            difference=lambda x,y:float(y['total_ms'])-float(x['total_ms'])
            margins=[difference(x,y) for x,y in pairs]
            perblock=[st.median(difference(x,y) for x,y in pairs if x['block']==str(i)) for i in blocks]
            perphoto=[st.median(difference(x,y) for x,y in pairs if x['photo']==p) for p in ('Tokyo','Alpine')]
            row=dict(candidate=case,control=challenger,pairs=len(a),pairs_faster=sum(x>0 for x in margins),
                     median_paired_saving_ms=st.median(margins),Tokyo_paired_saving_ms=perphoto[0],Alpine_paired_saving_ms=perphoto[1],
                     blocks_faster=sum(x>0 for x in perblock),min_block_saving_ms=min(perblock),max_block_saving_ms=max(perblock),
                     ratio=medians[challenger]/medians[case],pct_time_saved=100*(1-medians[case]/medians[challenger]),
                     filter_ratio=median(b,'filter_and_pack_ms')/median(a,'filter_and_pack_ms'))
            row.update({f'block{i}_ms':x for i,x in enumerate(perblock,1)})
            deltas.append(row)
            if case in ['HB8','HB8-bgra'] and challenger in [winner,'CV8','CV8-area2','HB-full']:print('pair',case,challenger,[round(x,4) for x in list(row.values())[2:13]])
    write('summary.csv',summary);write('paired.csv',deltas)
if __name__=='__main__':main()
