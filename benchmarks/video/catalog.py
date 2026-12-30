"""Validate demo files, then build the small static gallery catalog."""
import argparse
import json
import subprocess
from statistics import median

from record import CASES, DURATION, FPS, OUT, SIZE
from record_flutter import CLIPS

CATEGORIES = ('Glass', 'Comparisons', 'Stress tests', 'Flutter')
MANIFEST = OUT/'catalog.js'
LIVE = (
    ('orbit-full','Liquid orbit','17 liquid drops stretch, merge and separate above a neon skyline. A single changing outline clips the shared HyperBlur field.'),
    ('tide-full','Photon tide','40 liquid lenses merge along two waves over a procedural field of light. The package refreshes the background every frame.'),
    ('drift-full','Alpine drift','64 drifting droplets and their particles share a single blurred field. Compare the next clip for the same scene with separate filters.'),
    ('drift-individual','Alpine drift · Separate filters','Flutter applies a BackdropFilter to each of the 64 particle regions. Overlaps can receive more than one blur. Both recordings use the same moving contours and highlights.'),
)



def scenes():
    for n, (slug, title, scene, layout, methods, labels, description) in enumerate(CASES, 1):
        group = 0 if n <= 6 else 2 if 14 <= n <= 19 else 1
        yield dict(id=slug, title=title, number=n, category=CATEGORIES[group], renderer='Metal',
                   source='Photo · 1376 × 768' if scene < 2 else 'Procedural',
                   description=description)
    for n, (slug, title, description) in enumerate(CLIPS, len(CASES)+1):
        yield dict(id=slug, title=title, number=n, category='Flutter', renderer='Flutter',
                   source='Widget capture', description=description)

    for n,(name,title,description) in enumerate(LIVE, len(CASES)+len(CLIPS)+1):
        slug='live-'+name
        captured={}
        timing={}
        for key in SIZE:
            record=OUT.parents[2]/'benchmarks/results/live'/f'{slug}-{key}.json'
            data=json.loads(record.read_text())
            assert (data['sourceWidth'],data['sourceHeight']) == (SIZE[key],SIZE[key]*9//16)
            assert data['morph'] and data['minLoops'] < data['maxLoops']
            assert data['width']==SIZE[key] and data['seconds']==DURATION
            captured[key]=data['used']
            trials=[json.loads(line) for line in (record.parent/f'{key}.jsonl').read_text().splitlines()]
            trials=[r for r in trials if r['scene']==data['scene'] and r['method']==data['method']]
            assert len(trials)==3 and all(r['sourceWidth']==SIZE[key] for r in trials)
            timing[key]=dict(
                rasterUs=median(median(r['rasterUs']) for r in trials),
                uiUs=median(median(r['uiUs']) for r in trials),
                cadence=round(median(79e6/(r['vsyncUs'][-1]-r['vsyncUs'][0]) for r in trials),1))
        yield dict(id=slug, title=title,number=n,category='Live macOS',renderer='macOS',fps=60,
                   source='Full-resolution input',description=description,captured=captured,timing=timing)


    slug = 'live-depth'
    root = OUT.parents[2]/'benchmarks/results/focus'
    captured, timing = {}, {}
    for key, width in SIZE.items():
        data = json.loads((root/f'{slug}-{key}.json').read_text())
        assert data['width'] == data['sourceWidth'] == width
        assert data['height'] == data['sourceHeight'] == width*9//16
        assert data['seconds'] == DURATION and data['minRings'] < data['maxRings']
        captured[key] = data['used']
        trials = [r for r in json.loads((root/f'mac-{width}.json').read_text())['runs']
                  if r['count'] == 8 and r['method'] == 'atlas']
        assert len(trials) == 3 and all(r['width'] == width for r in trials)
        timing[key] = dict(
            rasterUs=median(median(r['raster']) for r in trials),
            uiUs=median(median(r['ui']) for r in trials),
            cadence=round(median((len(r['vsync'])-1)*1e6/(r['vsync'][-1]-r['vsync'][0])
                                 for r in trials), 1))
    yield dict(id=slug, title='Depth in motion', number=len(CASES)+len(CLIPS)+len(LIVE)+1,
               category='Live macOS', renderer='macOS', fps=60, source='Full-resolution input',
               description='100 droplets form liquid bridges and separate over a moving skyline. '
                           'Fifty pairs draw from eight blur strengths packed into one texture. '
                           'This recording uses the sparse atlas. Start with 1080p for motion.',
               captured=captured, timing=timing)


    for i, (slug, method, title, description) in enumerate([
        ('depth-five', 'box5', 'Fifty changing depths',
         'Each moving pair continuously changes its blur. Five fitted levels share one dense reduction. Compare the changing outlines with the next clip.'),
        ('liquid-focus', 'gpuBox5', 'Glass drawn in a shader',
         'The same blur, drawn through a GPU calculation of the liquid rim and glints. This experimental renderer was slower on the Mac.'),
        ('shuffled-glass', 'shuffle5', 'Shuffled glass',
         'Sixteen bilinear samples per tile. Watch the neon signs through the moving glass. Compare with Fifty changing depths for full coverage.'),
        ('minimax-glass', 'minimax5', 'Minimax glass',
         'The same city and 100 moving drops with the new 16-sample permutation. Its error bound assumes smooth shading. Detailed repeating patterns can still flicker.'),
        ('city-lights', 'mass5', 'City lights · Reuse',
         'The skyline stays still while small lights change behind 100 moving drops. A local area limit lets the same blur serve the whole sequence. Compare with City lights · Fresh.'),
        ('city-fresh', 'box5', 'City lights · Fresh',
         'The same animated lights and glass with a fresh dense blur every frame. Use 1080p to compare motion and 4K to inspect the glass.'),
        ('skyline-pan', 'pan5', 'Skyline · Nearest',
         '100 glass drops over a panning skyline. Nearest alignment can hold the blur in place before it jumps. Start with 1080p for motion.'),
        ('skyline-midpoint', 'mid5', 'Skyline · Midpoint',
         'The same pan, with each partial strip set halfway between its darkest and brightest possible sums. Watch the sun through the moving drops.'),
        ('skyline-linear', 'linear5', 'Skyline · Linear',
         'Ordinary linear interpolation of retained 8×8 averages. Compare the bright edges with Midpoint and Fresh at the same playback time.'),
        ('skyline-fresh', 'box5', 'Skyline · Fresh',
         'A fresh dense blur every frame. Compare this reference with the three retained versions. Real-time capture holds more frames at 4K.'),
        ('blend-project', 'gpuProject5', 'Afterglow · Five moments',
         'A radial wave reveals mountains through the city. Five color values per block update the blur under 100 liquid drops while both layers stay at full resolution.'),
        ('blend-fresh', 'gpuBox5', 'Afterglow · Fresh',
         'The same transition and outlines. Each frame first renders the full-size blend into a texture, then averages every pixel for blur.'),
        ('blend-quad', 'gpuQuad5', 'Afterglow · Sixteen regions',
         'Blend the average colors of sixteen smaller regions per block. Compare the sun and sky with Five moments at the same timestamp. Capture holds vary between clips.'),
        ('feed-rows', 'gpuRows5', 'Field notes · Cached rows',
         'A full-size scrolling feed redraws a moving chart every frame. Each card keeps one horizontal mean per 32 pixels per row. Watch the text and seams behind the moving drops.'),
        ('feed-fresh', 'gpuBox5', 'Field notes · Fresh',
         'The same feed is composited at full size and reduced from scratch. The animation follows the clock. Each recording has its own holds.'),
        ('feed-thin', 'gpuThin5', 'Field notes · Regular grid',
         'This cheaper control samples a regular 4 × 4 pattern in each block. Compare the fine vertical marks, borders and lettering with the cached rows.'),
    ], len(CASES)+len(CLIPS)+len(LIVE)+2):
        captured = {}
        for key,width in SIZE.items():
            data = json.loads((root/f'{slug}-{key}.json').read_text())
            assert data['width'] == data['sourceWidth'] == width
            assert data['height'] == data['sourceHeight'] == width*9//16
            assert data['seconds'] == DURATION and data['minRings'] < data['maxRings']
            assert data['method'] == method
            captured[key] = data['used']
        yield dict(id=slug, title=title, number=i, category='Live macOS', renderer='macOS',
                   fps=60, source='Full-resolution input', captured=captured,
                   description=description, repositoryVideo=True)


def verify(path, width, decode, fps=FPS):
    info = json.loads(subprocess.check_output(
        ['ffprobe', '-v', 'error', '-show_streams', '-of', 'json', path]))
    streams = info['streams']
    assert len(streams) == 1, path
    track = streams[0]
    assert (track['width'], track['height']) == (width, width*9//16), path
    assert track['codec_name'] == 'h264' and track['pix_fmt'] == 'yuv420p', path
    assert track['avg_frame_rate'] == f'{fps}/1', path
    assert int(track['nb_frames']) == fps*DURATION, path
    assert abs(float(track['duration']) - DURATION) < 1e-5, path
    if decode:
        # Decode every frame and check motion in the picture, excluding titles,
        # transport bar and footer. Luma ranges from 16 to 235 for limited SDR.
        raw = subprocess.check_output([
            'ffmpeg', '-xerror', '-loglevel', 'error', '-threads', '2', '-i', path,
            '-vf', 'select=not(mod(n\\,15)),crop=iw:ih*0.75,scale=160:90,format=gray',
            '-fps_mode', 'passthrough', '-f', 'rawvideo', 'pipe:1'])
        area = 160*90
        assert len(raw) == area*DURATION*fps//15, path
        assert len(set(raw[i:i+area] for i in range(0,len(raw),area))) > 1, path
    return path.stat().st_size


def build(decode):
    clips = list(scenes())
    assert len({c['id'] for c in clips}) == len(clips)
    for clip in clips:
        slug = clip['id']
        assert (OUT/f'{slug}.jpg').stat().st_size > 0, slug
        folder = OUT.parents[2]/'benchmarks/results/focus/video' if clip.get('repositoryVideo') else OUT
        clip['bytes'] = {key: verify(folder/f'{slug}-{key}.mp4', width, decode, clip.get('fps', FPS))
                         for key, width in SIZE.items()}
        print(f"Verified {slug}", flush=True)
    contents = dict(fps=FPS, seconds=DURATION, clips=clips)
    return '// Generated by benchmarks/video/catalog.py\nwindow.hyperBlurVideos = ' + json.dumps(
        contents, ensure_ascii=False, indent=2) + ';\n'


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--decode', action='store_true', help='Decode every video and check for movement')
    parser.add_argument('--check', action='store_true', help='Compare the catalog without modifying it')
    args = parser.parse_args()
    data = build(args.decode)
    if args.check:
        assert MANIFEST.read_text() == data, 'Regenerate the catalog'
    else:
        MANIFEST.write_text(data)
