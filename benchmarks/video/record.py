"""Produce independent 4K and HD demo renders. Run from any directory on macOS."""
import argparse
import subprocess
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = HERE.parents[1]/'docs/demos/comparisons'
FPS = 30
DURATION = 8
SIZE = {'1080p': 1920, '4k': 3840}
# File id, display title, scene, layout, input methods, labels, review note.
CASES = [
    ('tokyo-glass','Tokyo after dark',0,1,(1,0,0),['Moving glass  /  Complementary 16'],'Follow the edge of the moving lens through the neon reflections.'),
    ('alpine-wipe','Alpine skyline',1,0,(1,0,0),['Original    /    Complementary 16'],'A moving divider shows the transition from the sharp mountain ridge to the filtered sky.'),
    ('ribbon-grid','Twelve windows',2,4,(1,0,0),['12 panels  /  One filtered image'],'A 4 × 3 mask moves across continuously animated contour bands.'),
    ('orbit-glass','Orbital lights',3,1,(1,0,0),['Moving glass  /  Complementary 16'],'Track overlapping lights entering and leaving the frosted surface.'),
    ('dashboard','Scrolling tiles',10,4,(1,0,0),['12 panels  /  Scrolling controls'],'Small bright marks and hairlines move through a grid of glass regions.'),
    ('alpine-grid','Mountain windows',1,4,(1,0,0),['12 panels  /  One filtered image'],'The panel grid and camera move independently across the landscape.'),
    ('tokyo-methods','Neon comparison',0,2,(3,1,2),['Four taps','Complementary 16','Dense'],'Compare color stability on the same center crop during a slow camera pan.'),
    ('alpine-methods','Sunrise comparison',1,2,(7,1,4),['Bit reversal','Complementary 16','Apple MPS'],'Compare two equal-count permutations with the system blur on the same crop.'),
    ('ribbon-error','Contour differences',2,6,(1,4,0),['Complementary 16','Apple MPS','Absolute difference ×24'],'The right pane multiplies absolute RGB differences by 24 before encoding.'),
    ('neon-error','Signage differences',0,6,(1,2,0),['Complementary 16','Dense','Absolute difference ×24'],'See where the sparse estimate departs from the guarded dense path.'),
    ('tiles-equal','Equal sample counts',10,2,(8,7,1),['Regular grid','Bit reversal','Complementary 16'],'Sixteen bilinear reads per tile on all three paths. Inspect fine moving marks.'),
    ('synthetic','Benchmark pattern',4,0,(1,0,0),['Original    /    Complementary 16'],'The moving synthetic scene uses the same source kernel as the Metal benchmark.'),
    ('border','Border treatment',11,3,(5,1,0),['Repeat first tile','Clamp source edges'],'The two panes use identical left-half crops. Watch the bright stripe near each left edge.'),
    ('lines-v','Vertical lines',5,5,(3,1,2),['Four taps','Complementary 16','Dense'],'All 32 phases of one-pixel lines. Output brightness is multiplied by seven to reveal dark detail.'),
    ('lines-h','Horizontal lines',6,5,(3,1,2),['Four taps','Complementary 16','Dense'],'Compare horizontal coverage while one-pixel lines shift through all 32 phases. Brightness ×7.'),
    ('lines-d','Diagonal lines',7,5,(3,1,2),['Four taps','Complementary 16','Dense'],'A diagonal comb moves through 32 offsets. Brightness ×7 reveals residual variation.'),
    ('phase','Repeated texture',8,2,(0,1,2),['Source','Complementary 16','Dense'],'A repeated quarter-white mask moves one pixel at a time. The two filtered regions should stay gray.'),
    ('failure','Sampling counterexample',9,2,(0,1,2),['Source','Complementary 16','Dense'],'A constructed 128-pixel texture follows the sparse footprints. Alignment can turn dark gray into white.'),
    ('frequency','Frequency sweep',12,2,(8,1,2),['Regular grid','Complementary 16','Dense'],'A moving radial chirp exposes spatial frequencies that alias into visible bands.'),
    ('orbit-error','Highlight differences',3,6,(1,2,0),['Complementary 16','Dense','Absolute difference ×24'],'The right pane magnifies errors where sharp circular highlights overlap.'),
]


def title(text, size, x, y, color='white'):
    return (f"drawtext=fontfile='/System/Library/Fonts/Supplemental/Arial Bold.ttf':"
            f"text='{text}':fontcolor={color}:fontsize=h*{size}:x={x}:y=h*{y}-th/2")


def encode(index, case, resolution):
    key, name, scene, layout, methods, labels, _ = case
    w = SIZE[resolution]
    h = w*9//16
    high = w==3840
    target = OUT/f'{key}-{resolution}.mp4'
    tmp = OUT/f'.{target.stem}.tmp.mp4'
    frames = DURATION*FPS
    detail = 'PHOTO  1376 × 768' if scene < 2 else 'PROCEDURAL'
    if layout == 5:
        detail = 'BRIGHTNESS ×7'
    filters = [title(f'{index:02}    /    {name}',.040,'w*.028',.038),
               title(f'METAL     /     {w} × {h}     /     30 FPS',.025,'w*.972-tw',.052,'0x83EADA'),
               title(f'HYPERBLUR      /      σ 64 PX      /      {detail}',.020,'w*.028',.081,'0x98ADC4')]
    for i, label in enumerate(labels):
        filters.append(title(label,.032,f'w*{(i+.5)/len(labels)}-tw/2',.96))
    filters.append('scale=out_color_matrix=bt709:out_range=tv,format=yuv420p')
    start=time.monotonic()
    render=subprocess.Popen(['./render',*map(str,(w,scene,layout,frames,*methods))],cwd=HERE,stdout=subprocess.PIPE)
    try:
        ff=subprocess.run(['ffmpeg','-hide_banner','-loglevel','error','-y','-f','rawvideo','-pix_fmt','rgba',
                           '-s',f'{w}x{h}','-framerate',str(FPS),'-i','pipe:0','-an','-vf',','.join(filters),
                           '-c:v','libx264','-preset','veryfast','-crf','16',
                           '-maxrate','32M' if high else '14M','-bufsize','40M' if high else '18M',
                           '-colorspace','bt709','-color_primaries','bt709','-color_trc','bt709',
                           '-g',str(FPS),'-movflags','+faststart',tmp],stdin=render.stdout)
        render.stdout.close()
        assert render.wait()==0 and ff.returncode==0, key
        tmp.replace(target)
    finally:
        if render.poll() is None:
            render.terminate()
            render.wait()
    if not high:
        subprocess.run(['ffmpeg','-loglevel','error','-y','-ss','1.6','-i',target,
                        '-frames:v','1','-vf','scale=960:540','-q:v','2',OUT/f'{key}.jpg'],check=True)
    print(f'{key} {resolution} {target.stat().st_size/1e6:.2f} MB, {time.monotonic()-start:.1f}s',flush=True)


def compile_renderer():
    subprocess.run('xcrun -sdk macosx metal -std=metal3.2 -c render.metal -o render.air'.split(),cwd=HERE,check=True)
    subprocess.run('xcrun -sdk macosx metallib render.air -o render.metallib'.split(),cwd=HERE,check=True)
    subprocess.run(('clang++ -std=c++17 -O3 -fobjc-arc -framework Foundation -framework Metal '
                    '-framework MetalPerformanceShaders -framework CoreGraphics -framework ImageIO '
                    'render.mm -o render').split(),cwd=HERE,check=True)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--case',choices=[c[0] for c in CASES])
    parser.add_argument('--size',choices=list(SIZE))
    parser.add_argument('--skip-existing',action='store_true')
    args=parser.parse_args()
    OUT.mkdir(parents=True,exist_ok=True)
    compile_renderer()
    for n,case in enumerate(CASES,1):
        if args.case and args.case!=case[0]:
            continue
        for resolution in SIZE:
            if args.size and args.size!=resolution:
                continue
            if args.skip_existing and (OUT/f'{case[0]}-{resolution}.mp4').exists():
                continue
            encode(n,case,resolution)
