"""Capture settled Flutter widget frames through a temporary sandboxed macOS app."""
import argparse
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import time

from record import HERE, OUT, FPS, SIZE, DURATION

CLIPS = [
    ('flutter-card','Drifting card','A single HyperBlurCard moves over animated color bands. The scope samples the full image.'),
    ('flutter-shared','Shared capture','Four individual cards share the default balanced reduced capture. Compare the next clip on the same scene.'),
    ('flutter-dense','Fine details','The same moving hairlines and cards with dense full-resolution reduction.'),
    ('flutter-batch','32 glass panels','One HyperBlurPanelGroup clips 32 rounded shapes over a full-capture background.'),
    ('flutter-temporal','Scroll history','The temporal tier reprojects the captured field by 2.5 logical pixels per frame on a scrolling tile grid.'),
    ('flutter-overlap','Layered panels','Six overlapping rounded regions share one union clip. Their intersections receive the same blur once.'),
    ('flutter-original','Moving lines · Original','Full capture using the original complementary layout. Compare the next two clips at the same frame and resolution.'),
    ('flutter-spectral','Moving lines · Spectral','Same moving lines and glass cards with the spectral layout. Watch the brightness inside the cards.'),
    ('flutter-cache','Moving lines · Cached','Spectral sampling, with a shared intermediate texture for cubic reconstruction. Compare against the previous clip.'),
    ('flutter-grid-cache','Panel grid · Cached','Same 32 moving panels as clip 24, using spectral sampling and cached cubic reconstruction.'),
    ('flutter-fitted','Moving lines · Fitted','Same scene as clips 27–29, with spectral sampling and curvature-corrected knots. Compare the brightness and movement of the lines behind the glass.'),
    ('flutter-grid-fit','Panel grid · Fitted','Compare the 32 moving panels against clips 24 and 30. The fitted grid has about one quarter as many texels as the 4× cache.'),
]


def build(project):
    root=HERE.parents[1]
    subprocess.run(['flutter','create','--no-pub','--platforms=macos','--project-name','blur_video',project],check=True)
    (project/'lib/main.dart').write_text((HERE/'flutter_frames.dart').read_text())
    (project/'pubspec.yaml').write_text((root/'example/pubspec.yaml').read_text().replace('path: ../',f'path: {root}'))
    subprocess.run(['flutter','pub','get'],cwd=project,check=True)
    subprocess.run(['flutter','build','macos','--profile','--no-pub'],cwd=project,check=True)
    return project/'build/macos/Build/Products/Profile/blur_video.app/Contents/MacOS/blur_video'


def capture(app, index, resolution, frames, dest):
    w=SIZE[resolution]
    h=w*9//16
    key=CLIPS[index][0]
    target=dest/f'{key}-{resolution}.mp4'
    tmp=dest/f'.{target.stem}.tmp.mp4'
    start=time.monotonic()
    env=dict(os.environ, HB_WIDTH=str(w),HB_CASE=str(index),HB_FRAMES=str(frames))
    process=subprocess.Popen([app],env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
    try:
        for line in process.stdout:
            if 'HB_STREAM ' in line:
                port=int(line.split('HB_STREAM ')[-1])
                break
            if 'Error' in line or 'Exception' in line:
                raise RuntimeError(line)
        else:
            raise RuntimeError('No frame stream')
        with socket.create_connection(('127.0.0.1',port),timeout=90) as stream:
            stream.setblocking(True)
            command=['ffmpeg','-loglevel','error','-y','-f','rawvideo','-pix_fmt','rgba',
                     '-s',f'{w}x{h}','-framerate',str(FPS),'-i','pipe:0',
                     '-frames:v',str(frames),'-an','-vf','scale=out_color_matrix=bt709:out_range=tv,format=yuv420p',
                     '-c:v','libx264','-threads','4','-preset','veryfast','-crf','16',
                     '-maxrate','32M' if w==3840 else '14M','-bufsize','40M' if w==3840 else '18M',
                     '-colorspace','bt709','-color_primaries','bt709','-color_trc','bt709',
                     '-g',str(FPS),'-movflags','+faststart',tmp]
            subprocess.run(command,stdin=stream,check=True,timeout=600)
        n=int(subprocess.check_output(['ffprobe','-v','error','-show_entries','stream=nb_frames',
                                       '-of','csv=p=0',tmp],text=True))
        if n!=frames:
            raise RuntimeError(f'Frame count {n} differs from expected {frames}')
        tmp.replace(target)
    finally:
        if process.poll() is None:
            process.terminate()
        process.wait()
    if w==1920:
        subprocess.run(['ffmpeg','-loglevel','error','-y','-ss',str(min(1.6,frames/FPS/2)),
                        '-i',target,'-frames:v','1','-vf','scale=960:540','-q:v','2',dest/f'{key}.jpg'],check=True)
    print(f'{key} {resolution} {target.stat().st_size/1e6:.2f} MB, {time.monotonic()-start:.1f}s',flush=True)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--case',choices=[c[0] for c in CLIPS])
    parser.add_argument('--size',choices=list(SIZE))
    parser.add_argument('--skip-existing',action='store_true')
    args=parser.parse_args()
    OUT.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='hb-video-') as temp:
        app=build(Path(temp)/'app')
        for index,(key,_,_) in enumerate(CLIPS):
            if args.case and args.case!=key:
                continue
            for resolution in SIZE:
                if args.size and args.size!=resolution:
                    continue
                if args.skip_existing and (OUT/f'{key}-{resolution}.mp4').exists():
                    continue
                capture(app,index,resolution,DURATION*FPS,OUT)
