(() => {
  'use strict';
  const get = id => document.getElementById('stream-' + id);
  const phone = get('device'), load = get('load'), session = get('session'), metric = get('metric');
  const feed = {
    gpuRows5: 'Cached rows', gpuCopy5: 'Rows + copy', gpuAll5: 'Dense strips',
    gpuStrip5: 'Mirror strips', gpuThin5: 'Regular grid', gpuMirror5: 'Mirror + copy',
    gpuMinimax5: 'Minimax + copy', gpuBox5: 'Fresh dense', gpuEngine5: 'Flutter grid',
    gpuClear: 'No blur', box5: 'Dense · clips', clear: 'Clear · clips'
  };
  const video = {
    halfDense: 'Dense · 1 tap', quarterDense: 'Dense · 4 taps', dense: 'Dense · 16 taps',
    copyDense: 'RGB + dense', copy16: 'RGB + minimax', copySplit32: 'RGB + split 32',
    split32: 'Split 32', mirror: 'Mirror 32', split16: 'Split 16', minimax: 'Minimax 16',
    splitGrid: 'Split grid', lattice: 'Regular grid', clear: 'No blur'
  };
  const studies = {feed:'First · cache and copy', strip:'Second · direct strips',
    video:'First · direct reads', split:'Second · split reads',
    stages:'Third · isolated costs', replay:'Repeat · isolated costs'};
  const measures = {
    feed:['App frames / second', 'Build median · ms', 'Raster median · ms',
      'Raster p95 · ms', 'Frame span p95 · ms', 'Long gaps · %'],
    video:['Blur preparation · ms', 'Complete draw · ms', 'Unpaced frames / second', 'Acquire frame · ms']
  };
  const isVideo = () => load.value === 'video';
  const current = () => (isVideo() ? window.hbStream.video : window.hbStream.feed)[phone.value];
  function choices(el, entries, preferred) {
    el.replaceChildren(...entries.map(([k, title]) => new Option(title, k)));
    if (entries.some(([k]) => String(k) === preferred)) el.value = preferred;
  }
  function reset() {
    const keys = Object.keys(current());
    choices(session, keys.map(k => [k, studies[k]]), isVideo() ? keys.at(-1) : 'feed');
    measuresForSession();
  }
  function measuresForSession() {
    const options = Object.entries(isVideo() ? measures.video : measures.feed);
    const prep = ['stages','replay'].includes(session.value);
    if (isVideo() && !prep) options.shift();
    choices(metric, options, isVideo() && !prep ? '1' : '0');
    render();
  }
  function render() {
    const d = current()[session.value], v = isVideo(), m = Number(metric.value);
    const source = v ? d.chart : d.stats[load.value];
    const rows = [];
    for (const [k,title] of Object.entries(v ? video : feed)) {
      if (!source[k]) continue;
      const values = v ? source[k][0][m] : source[k].map(x => x[m]);
      if (!values.length) continue;
      const quality = v ? source[k][1] : d.qa[{
        gpuRows5:'rows',gpuCopy5:'rows',gpuStrip5:'strip',gpuThin5:'thin',gpuMirror5:'mirror',
        gpuMinimax5:'minimax',gpuAll5:'all'
      }[k]];
      const [low,mid,high] = [...values].sort((a,b) => a-b);
      rows.push({title,values,low,mid,high,peak:quality?.[v ? 1 : 0]});
    }
    const rate = v ? m === 2 : m === 0;
    const fmt = n => n.toFixed(rate ? 1 : 2);
    const best = (rate ? Math.max : Math.min)(...rows.filter(r => !/No blur|Clear/.test(r.title)).map(r => r.mid));
    const max = Math.max(1,...rows.map(r => r.high));
    const pct = n => 100*n/max + '%';
    const heat = d.thermal.some(n=>n>0) ? ' · Thermal status ' + d.thermal.join(', ') + ' reported' : '';
    get('meta').textContent = (v ? d.width+' × '+d.height+' · 112 decoded frames' :
      d.size[0]+' × '+d.size[1]+' · '+d.size[2]+' Hz · 108 app frames') +
      ' per round · ' + (rate ? 'Higher is better' : 'Lower is better') + heat;
    const bars = get('bars'), table = get('trials');
    bars.replaceChildren();
    table.replaceChildren();
    const head = table.createTHead().insertRow();
    for (const title of ['Method','Run 1','Run 2','Run 3','Peak Δ']) {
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
      [r.title,...r.values.map(fmt),r.peak ?? '—'].forEach(s => tr.insertCell().textContent = s);
    }
    get('note').textContent = 'Bars show the median. White ticks span the three rounds. Teal marks the best measured blur median for this metric. ' +
      (v ? ['Preparation ends after all five blur levels. It includes the RGB copy where used. Each timing waits for GPU completion.',
        'Synchronized draw includes the full video, five blur levels and droplets. Decoder acquisition and buffer swap are outside this interval.',
        'Unpaced throughput includes acquisition, rendering, swap and pacing. The clip normally plays at 30 fps. This measures capacity, not display rate.',
        'Decoder acquisition ends when the new frame is latched. It can include waits for the previous frame.'][m] :
        'Flutter reports app frames and rendering stages. A long gap spans more than 1.5 refresh periods. The last two rows use separate clips for the droplets.');
    get('quality').textContent = 'Peak Δ is the largest channel difference over all five stored levels against fresh dense blur in ' +
      (v ? '48 decoded frames. RGB + dense is the reference. The dense labels count decoder lookups per first-pass output.' :
        '16 probes with a chart updating every frame. The same probes apply across all three loads.') +
      ' Units are levels out of 255. A dash means the comparison is unavailable or inapplicable.';
    get('file').href = 'https://github.com/Rahiche/hyperblur/blob/main/benchmarks/results/focus/'+phone.value+'-'+session.value+'.json';
  }
  [phone,load].forEach(s => s.addEventListener('change',reset));
  session.addEventListener('change',measuresForSession);
  metric.addEventListener('change',render);
  reset();
})();
