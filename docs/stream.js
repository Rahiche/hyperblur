(() => {
  'use strict';
  const get = id => document.getElementById('stream-' + id);
  const phone = get('device'), load = get('load'), session = get('session'), metric = get('metric');
  const feed = {
    cards: 'Card snapshots', image: 'One input image', canvas: 'Canvas', wide: 'Canvas · wide',
    gpuRows5: 'Cached rows', gpuCopy5: 'Rows + copy', gpuAll5: 'Dense strips',
    gpuStrip5: 'Mirror strips', gpuThin5: 'Regular grid', gpuMirror5: 'Mirror + copy',
    gpuMinimax5: 'Minimax + copy', gpuBox5: 'Fresh dense', gpuEngine5: 'Flutter grid',
    gpuOpen5: 'Wide bounds', gpuBound5: 'Tight bounds', gpuFlat5: 'One image',
    gpuJoined5: 'Joined passes', gpuFused5: 'One + tight', gpuQuick5: 'Sparse + tight', gpuEngineBound5: 'Flutter + tight',
    gpuClear: 'No blur', box5: 'Dense · clips', clear: 'Clear · clips'
  };
  const video = {
    halfDense: 'Dense · 1 tap', quarterDense: 'Dense · 4 taps', dense: 'Dense · 16 taps',
    copyDense: 'RGB + dense', copy16: 'RGB + minimax', copySplit32: 'RGB + split 32',
    split32: 'Split 32', mirror: 'Mirror 32', split16: 'Split 16', minimax: 'Minimax 16',
    splitGrid: 'Split grid', lattice: 'Regular grid', clear: 'No blur'
  };
  const metal = {
    rgbDense: 'RGB + dense', pairedDense: 'Paired dense', planes: 'Dense planes',
    thinY: 'Sparse luma', thinUV: 'Sparse chroma', thinBoth: 'Both sparse',
    lattice: 'Grid · group', laneGrid: 'Grid · thread',
    lane16: 'Minimax 16', lane32: 'Mirror 32',
    triangle: 'Full triangle', cellRGB: 'Cells · RGB', cellPlanes: 'Cells · planes',
    cellPaired: 'Cells · paired', cell16: 'Cells · minimax', cellGrid: 'Cells · grid',
    planeDraw: 'Specialized', boundedDraw: 'Skip pose', clear: 'No blur'
  };
  const studies = {widget:'Public widget', live:'Live glass · A', 'live-b':'Live glass · B', feed:'Cache and copy', strip:'Direct strips',
    a:'Metal · session A', b:'Metal · session B',
    'cells-a':'Draw controls · A', 'cells-b':'Draw controls · B',
    video:'First · direct reads', split:'Second · split reads',
    stages:'Third · isolated costs', replay:'Repeat · isolated costs'};
  const measures = {
    feed:['App frames / second', 'Build median · ms', 'Raster median · ms',
      'Raster p95 · ms', 'Frame span p95 · ms', 'Long gaps · %', 'Frame span median · ms',
      'Raster median · % of frame budget', 'Frame span median · % of frame budget'],
    video:['Blur preparation · ms', 'Complete draw · ms', 'Unpaced frames / second', 'Acquire frame · ms'],
    metal:['Blur preparation · GPU ms', 'Complete draw · GPU ms',
      'Preparation · % of frame budget', 'Complete draw · % of frame budget']
  };
  const isVideo = () => load.value === 'video';
  const isApple = () => phone.value.startsWith('iphone');
  const isMetal = () => isApple() && isVideo();
  const current = () => (isVideo() ? window.hbStream.video : window.hbStream.feed)[phone.value];
  function choices(el, entries, preferred) {
    el.replaceChildren(...entries.map(([k, title]) => new Option(title, k)));
    if (entries.some(([k]) => String(k) === preferred)) el.value = preferred;
  }
  function reset() {
    const keys = Object.keys(current()).filter(k => isVideo() || current()[k].stats[load.value]);
    const preferred = isMetal() ? 'b' : isVideo() ? keys.at(-1) :
      keys.includes('live') ? 'live' : keys[0];
    choices(session, keys.map(k => [k, studies[k]]), preferred);
    measuresForSession();
  }
  function measuresForSession() {
    let options = Object.entries(isMetal() ? measures.metal : isVideo() ? measures.video : measures.feed);
    const prep = isMetal() || ['stages','replay'].includes(session.value);
    if (isVideo() && !prep) options.shift();
    if (isMetal() && current()[session.value].differences) {
      options = options.filter(([id]) => id === '1' || id === '3');
    }
    const first = current()[session.value].draws && isApple() ? '6' : isVideo() ? (prep && !isMetal() ? '0' : '1') : (isApple() ? '2' : '0');
    choices(metric, options, first);
    render();
  }
  function render() {
    const d = current()[session.value], v = isVideo(), m = Number(metric.value);
    const widget = session.value === 'widget', live = !!d.draws;
    const single = live && !widget && load.value !== '18';
    get('errors').hidden = !v;
    const error = v ? Number(get('error').value) : 0;
    const budget = v ? isMetal() && m >= 2 : m >= 7;
    const hz = window.hbStream.feed[phone.value].feed.size[2];
    const column = !budget ? m : v ? m - 2 : m === 7 ? 2 : 6;
    const period = budget ? ' The reference budget is '+(1000/hz).toFixed(2)+' ms at '+hz+' Hz. The percentages describe a share of this reference interval.' : '';
    const source = v ? d.chart : d.stats[load.value];
    const rows = [];
    for (const [k,title] of Object.entries(isMetal() ? metal : v ? video : feed)) {
      if (!source[k]) continue;
      const times = v ? source[k][0][column] : source[k].map(x => x[column]);
      const values = budget ? times.map(t => t * hz / 10) : times;
      if (!values.length) continue;
      const quality = v ? source[k][1] : live ? (single ? null : d.draws[k]) : d.qa[{
        gpuRows5:'rows',gpuCopy5:'rows',gpuStrip5:'strip',gpuThin5:'thin',gpuMirror5:'mirror',
        gpuMinimax5:'minimax',gpuAll5:'all'
      }[k]];
      const [low,mid,high] = [...values].sort((a,b) => a-b);
      rows.push({title,values,low,mid,high,peak:quality?.[error]});
    }
    const rate = v ? !isMetal() && m === 2 : m === 0;
    const fmt = n => budget ? n.toFixed(2)+'%' : n.toFixed(rate ? 1 : isMetal() ? 3 : 2);
    const best = (rate ? Math.max : Math.min)(...rows.filter(r => !/No blur|Clear/.test(r.title)).map(r => r.mid));
    const max = Math.max(1,...rows.map(r => r.high));
    const pct = n => 100*n/max + '%';
    const heat = d.thermal.some(n=>n>0) ? ' · Thermal status ' + d.thermal.join(', ') + ' reported' : '';
    get('meta').textContent = (isMetal() ? d.gpu+' · ' : '') +
      (v ? d.width+' × '+d.height+' · 112 decoded frames' :
      d.size[0]+' × '+d.size[1]+' · '+d.size[2]+(isApple() ? ' Hz maximum' : ' Hz')+' · 108 app frames') +
      ' per round · ' + (rate ? 'Higher is better' : 'Lower is better') + heat;
    const bars = get('bars'), table = get('trials');
    bars.replaceChildren();
    table.replaceChildren();
    const head = table.createTHead().insertRow();
    const errorLabel = ['Peak Δ','Peak Δ','Motion Δ','Image Δ'][error];
    for (const title of ['Method','Run 1','Run 2','Run 3',...(single ? [] : [errorLabel])]) {
      const cell = document.createElement('th');
      cell.scope = 'col';
      cell.textContent = title;
      head.append(cell);
    }
    const body = table.createTBody();
    for (const r of rows) {
      const bar = document.createElement('div');
      bar.className = 'blend-row' + (r.mid === best ? ' selected' : '');
      const track = document.createElement('div'), fill = document.createElement('i'), bounds = document.createElement('b');
      fill.style.width = pct(r.mid);
      bounds.style.left = pct(r.low);
      bounds.style.width = pct(r.high-r.low);
      track.append(fill,bounds);
      const value = document.createElement('strong');
      value.textContent = fmt(r.mid);
      bar.append(r.title,track,value);
      bars.append(bar);
      const tr = body.insertRow();
      [r.title,...r.values.map(fmt),...(single ? [] : [r.peak ?? '—'])].forEach(s => tr.insertCell().textContent = s);
    }
    get('note').textContent = 'Bars show the median. White ticks span the three rounds. Teal marks the best measured blur median for this metric. ' +
      (isMetal() ? [
        'GPU time covers reduction and all five blur levels, including RGB staging where used. The decoder supplies fresh luma and chroma planes each frame.',
        'GPU time covers preparation and a full offscreen render with moving glass. Decoding and display presentation are excluded. Android measures a different interval.'][column] +
        period :
      v ? ['Preparation ends after all five blur levels. It includes the RGB copy where used. Each timing waits for GPU completion.',
        'Synchronized draw includes the full video, five blur levels and droplets. Decoder acquisition and buffer swap are outside this interval.',
        'Unpaced throughput includes acquisition, rendering, swap and pacing. The clip normally plays at 30 fps. This measures processing capacity.',
        'Decoder acquisition ends when the new frame is latched. It can include waits for the previous frame.'][m] :
        'Flutter reports app frames and rendering stages. Frame span runs from vsync to raster finish and excludes display presentation. A long gap spans more than 1.5 refresh periods. ' +
        (isApple() ? 'The threshold uses the screen maximum and can count intentional refresh changes. ' : '') +
        (widget ? 'All four methods use HyperBlurLive with five dense levels and 100 moving drops. Card snapshots creates a texture per card, then combines them. One input image draws directly into a single image. Canvas uses the widget’s own drawing callback. Canvas · wide disables tight drawing bounds.' :
        live ? (single ?
          (load.value === '20' ? 'Flutter draws a new full-size gradient and moving shapes every frame. ' : 'Flutter generates a new full-size landscape every frame and switches scenes every 45 frames. ') +
          'Tight bounds draws only the possible glass area. Flutter + tight uses calibrated engine filters with the same painter.' :
          'Each visible card is regenerated. One image paints all cards into a single full-size target. One + tight adds the smaller drawing rectangles. Flutter + tight uses both changes with calibrated engine filters. Sparse + tight can miss fine detail.') :
          'The last two rows use separate clips for the droplets.') + period);
    if (d.qa?.combined) {
      get('note').textContent += ' Joined passes records both filter directions in one image. Its stored blur levels differed from the two-image path by at most '+d.qa.combined[0]+' out of 255 in 16 feed probes.';
    }
    const qualityNotes = [
      'Peak Δ compares all five stored blur levels against fresh dense blur at 16 positions with an animated chart. The same probes apply across the three loads.',
      'Peak Δ compares all five stored levels over '+(isMetal() ? '128' : '48')+' decoded frames.',
      'Motion Δ measures the largest change in signed error between adjacent frames at the same stored position. It includes scene cuts. '+(isMetal() ? 'All 127 frame pairs were checked.' : 'The probes sample 31 adjacent pairs.'),
      'Image Δ compares complete output images on '+(isMetal() ? 'the first and last frame of each shot (eight frames).' : 'four decoded frames (8, 32, 64 and 96).')
    ];
    get('quality').textContent = qualityNotes[error] +
      (v ? ' The reference is RGB + dense. ' : ' ') +
      'Differences are in color levels out of 255. A dash means the comparison is unavailable or inapplicable.';
    if (live) {
      get('quality').textContent = single ? 'Full-image differences were measured separately on the changing feed. This workload measures live app timing on generated imagery, excluding any video decoder.' :
        'Peak Δ is the worst RGB difference across five complete feed renders, in levels out of 255. Tight bounds uses Wide bounds as reference. The other checked methods use Fresh dense. A dash means no direct full-image comparison.';
    }
    if (widget) {
      get('quality').textContent = 'Peak Δ compares all RGB channels with the Canvas path on two complete feed frames. Each method uses the same motion steps. The widget repaints without rebuilding its parent during the measured frames.';
    }
    if (d.differences) {
      get('note').textContent += ' Full triangle moves the dense draw to a fragment shader. Cells share pose calculations across each droplet pair. Specialized uses a dedicated compute shader. Skip pose also avoids shape calculations outside the possible glass area. No blur uses the original draw with this shortcut disabled.';
      const peak = Math.max(...Object.values(d.differences).map(v => v[0]));
      get('quality').textContent += ' Across every output pixel of all 128 frames, the four alternative dense-plane draws differed from Dense planes by at most '+peak+' out of 255 per channel.';
    }
    const root = 'https://github.com/Rahiche/hyperblur/blob/main/';
    get('file').href = root+'benchmarks/results/'+(isMetal() ? 'metal-video/' : 'focus/')+phone.value+'-'+session.value+'.json';
    get('protocol').href = root+(live ? 'benchmarks/focus#live-glass-on-changing-frames' : isMetal() ? 'benchmarks/ports/metal_video'+(d.differences ? '#full-scene-composition-controls' : '') :
      isApple() ? 'benchmarks/focus#physical-iphone-runs' : 'doc/BENCHMARKS.md#changing-backgrounds-on-android');
  }
  [phone,load].forEach(s => s.addEventListener('change',reset));
  session.addEventListener('change',measuresForSession);
  metric.addEventListener('change',render);
  get('error').addEventListener('change',render);
  reset();
})();
