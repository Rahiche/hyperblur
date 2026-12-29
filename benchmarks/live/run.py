"""Measure unrecorded frame timings or export timestamped widget captures."""
import argparse
import bisect
import json
import os
from pathlib import Path
import subprocess as sp
import tempfile
import time

from build import ROOT, BIN

DATA = ROOT/'benchmarks/results/live'
OUT = ROOT/'docs/demos/comparisons'
SCENES = ['orbit','tide','drift']
SIZES = {'1080p':1920,'4k':3840}
SECONDS = 8


def run(action,width,scene=0,method='full'):
    env = dict(os.environ,HB_WIDTH=str(width),HB_ACTION=action,HB_METHOD=method,
               HB_SCENE=str(scene),HB_SECONDS=str(SECONDS))
    results=[]
    with tempfile.TemporaryDirectory() as tmp:
        log = Path(tmp)/'glass.log'
        with log.open('w') as stream:
            process=sp.Popen([BIN],stdout=stream,stderr=sp.STDOUT,env=env)
            try:
                until=time.monotonic()+420
                while time.monotonic()<until:
                    s=log.read_text()
                    if 'HB_FAILED' in s or 'flutter: #0 ' in s:
                        raise RuntimeError(s[-1500:])
                    if 'HB_DONE' in s or 'HB_CAPTURE ' in s:
                        break
                    if process.poll() is not None or 'Unhandled Exception' in s:
                        raise RuntimeError(s[-1500:])
                    time.sleep(.25)
                else:
                    raise TimeoutError(s[-1500:])
            finally:
                if process.poll() is None:
                    process.terminate()
                process.wait()
        for line in s.splitlines():
            if 'HB_RESULT ' in line or 'HB_CAPTURE ' in line:
                results.append(json.loads(line.split('HB_RESULT ')[-1].split('HB_CAPTURE ')[-1]))
    if not results or any((r['width'],r['height'])!=(width,width*9//16) or (r['sourceWidth'],r['sourceHeight'])!=(width,width*9//16) for r in results):
        raise ValueError(str(results)[:200])
    return results


def record(scene,key,method):
    width=SIZES[key]
    height=width*9//16
    stem='live-'+SCENES[scene]+'-'+method
    path=OUT/f'{stem}-{key}.mp4'
    scratch=path.with_suffix('.tmp.mp4')
    row,=run('record',width,scene,method)
    assert row['morph'] and row['minLoops'] < row['maxLoops'], row.get('minLoops')
    folder=Path(row.pop('folder'))
    assert folder.name.startswith('glass_motion_') and folder.is_dir()
    stamps=row['framesUs']
    assert sorted(set(stamps))==stamps and stamps[0]<200000 and stamps[-1]>(SECONDS-.25)*1e6
    # Hold the most recent actual frame. Never compress a slow run in time.
    ix=[max(0,bisect.bisect_right(stamps,frame*1000000/60)-1) for frame in range(60*SECONDS)]
    row.update(scene=scene,method=method,seconds=SECONDS,used=len(set(ix)))
    print(stem,key,len(stamps),'readbacks,',row['used'],'distinct timestamps in 480 frames',flush=True)
    rate='19M' if key=='4k' else '8M'
    command=['ffmpeg','-v','error','-y','-f','rawvideo','-pixel_format','rgba','-video_size',f'{width}x{height}',
             '-framerate','60','-i','pipe:0','-an','-vf','scale=out_color_matrix=bt709:out_range=tv,format=yuv420p',
             '-c:v','libx264','-preset','veryfast','-crf','17','-maxrate',rate,'-bufsize',rate,
             '-colorspace','bt709','-color_primaries','bt709','-color_trc','bt709',
             '-g','60','-movflags','+faststart',scratch]
    with sp.Popen(command,stdin=sp.PIPE) as enc:
        prev=-1
        for i in ix:
            if prev!=i:
                pixels=(folder/f'{stamps[i]}.rgba').read_bytes()
                assert len(pixels)==width*height*4
                prev=i
            enc.stdin.write(pixels)
        enc.stdin.close()
        assert enc.wait()==0
    scratch.replace(path)
    (DATA/f'{stem}-{key}.json').write_text(json.dumps(row)+'\n')
    if key=='1080p':
        sp.run(['ffmpeg','-v','error','-y','-ss','2.5','-i',path,'-frames:v','1',
                '-vf','scale=960:540','-q:v','2',OUT/f'{stem}.jpg'],check=True)
    for stamp in stamps:
        (folder/f'{stamp}.rgba').unlink()
    folder.rmdir()


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action',choices=['bench','record','play'])
    parser.add_argument('--size',choices=list(SIZES))
    parser.add_argument('--scene',choices=SCENES)
    parser.add_argument('--method',choices=['full','fitted','shared','individual'],default='full')
    args=parser.parse_args()
    DATA.mkdir(parents=True,exist_ok=True)
    if args.action=='play':
        sp.run([BIN],env=dict(os.environ,HB_ACTION='play',HB_WIDTH=str(SIZES[args.size or '1080p']),
                  HB_METHOD=args.method,HB_SCENE=str(SCENES.index(args.scene or 'orbit'))),check=True)
    else:
        for key,width in SIZES.items():
            if args.size and args.size!=key:
                continue
            if args.action=='bench':
                rows=run('bench',width)
                assert len(rows)==36
                (DATA/(key+'.jsonl')).write_text(''.join(json.dumps(r)+'\n' for r in rows))
                print('Measured',len(rows),'runs',key,flush=True)
            else:
                for i,name in enumerate(SCENES):
                    if args.scene and args.scene!=name:
                        continue
                    record(i,key,args.method)
