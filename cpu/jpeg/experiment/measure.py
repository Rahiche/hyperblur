from cases import *
import random, csv
def main():
    suite=Suite()
    xs=inputs()
    print('OpenCV',cv.__version__,'NumPy',np.__version__,'threads',cv.getNumThreads(),'OpenCL',cv.ocl.useOpenCL())
    print([s for s in cv.getBuildInformation().splitlines() if 'JPEG:' in s])
    for a in xs:print('Input',digest(a),len(a))
    names=list(suite.cases)
    truth={}
    with open('trials.csv','w') as f:
        table=csv.writer(f)
        table.writerow(['block','round','photo','order','method','total_ms','decode_ms','filter_and_pack_ms','encode_ms','bytes','cpu_ms'])
        for block in range(1,7):
            rng=random.Random(98312+block)
            keys=[0,1]*8;rng.shuffle(keys)
            totals={name:[] for name in names}
            for j,i in enumerate([0,1,0,1]+keys,start=-4):
                order=names.copy();rng.shuffle(order)
                for pos,m in enumerate(order):
                    tc=time.process_time_ns()
                    encoded,t=suite.time_one(xs[i],m)
                    cpu=(time.process_time_ns()-tc)/1e6
                    ch=digest(encoded)
                    if (m,i) not in truth:truth[m,i]=ch
                    assert ch==truth[m,i]
                    if j>=0:
                        table.writerow([block,j,photos[i],pos,m,*t,len(encoded),cpu])
                        totals[m].append(t[0])
                    del encoded
            f.flush()
            print('Block',block,'total medians in ms', {k:round(st.median(v),3) for k,v in totals.items()},flush=True)
    Path('digests.json').write_text(json.dumps({k:[truth[k,i] for i in range(2)] for k in names},indent=1))
    suite.close()
if __name__=='__main__':main()
