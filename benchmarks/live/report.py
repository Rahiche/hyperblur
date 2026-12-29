"""Summarize unrecorded profile runs and check published video timestamps."""
import json
from bisect import bisect_right
from statistics import median
from pathlib import Path
from math import ceil

DATA = Path(__file__).resolve().parents[1]/'results/live'


def report(name,width):
    rows=list(map(json.loads,(DATA/f'{name}.jsonl').read_text().splitlines()))
    assert len(rows)==36
    print('scene method raster_ms p95_ms UI_ms callbacks_per_s runtimes_ms')
    for scene in range(3):
        for method in ['full','fitted','shared','individual']:
            trials=[r for r in rows if r['scene']==scene and r['method']==method]
            assert len(trials)==3
            assert all(r['morph'] and r['sourceWidth']==width and r['sourceHeight']==width*9//16 for r in trials)
            elapsed=[]
            for trial in trials:
                assert trial['width']==width and trial['height']==width*9//16
                t=trial['vsyncUs']
                assert len(t)==len(trial['uiUs'])==len(trial['rasterUs'])==80
                assert all(x<y for x,y in zip(t,t[1:]))
                elapsed.append(79e6/(t[-1]-t[0]))
            runs=[median(r['rasterUs'])/1000 for r in trials]
            p95=[sorted(r['rasterUs'])[ceil(80*.95)-1]/1000 for r in trials]
            ui=[median(r['uiUs'])/1000 for r in trials]
            print(scene,method,*[round(v,3) for v in (median(runs),median(p95),median(ui),median(elapsed),*runs)])


if __name__=='__main__':
    report('1080p',1920)
    report('4k',3840)
    captures=sorted(DATA.glob('live-*.json'))
    assert len(captures)>=8
    for path in captures:
        data=json.loads(path.read_text())
        stamps=data['framesUs']
        assert sorted(set(stamps))==stamps
        width=3840 if path.stem.endswith('-4k') else 1920
        assert data['sourceWidth']==data['width']==width
        assert data['sourceHeight']==data['height']==width*9//16
        assert data['morph'] and data['minLoops']<data['maxLoops']
        slots=range(data['seconds']*60)
        assert len({max(0,bisect_right(stamps,i*1e6/60)-1) for i in slots})==data['used']
        print(path.stem,len(stamps),data['used'],max(y-x for x,y in zip(stamps,stamps[1:]))/1000,'ms maximum timestamp gap')
