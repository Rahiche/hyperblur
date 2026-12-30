(() => {
  'use strict';
  const get = id => document.getElementById('decoder-'+id);
  const device = get('device'), mode = get('mode'), study = get('study'), metric = get('metric');
  const sessions = {dense:'Dense · first session', repeat:'Dense · repeat', single:'Single pass · exploratory', stratified:'Sparse · experimental'};
  const metrics = {
    native:'Native render · ms', update:'Video update · median ms', update95:'Video update · p95 ms',
    costly:'Updates over 33.3 ms · %', span:'Flutter frame span · ms', raster:'Flutter raster · ms',
    rate:'Completed updates / second'
  };
  const root = 'https://github.com/Rahiche/hyperblur/blob/main/benchmarks/results/video-flutter/';
  const med = a => [...a].sort((x,y)=>x-y)[1];
  function choices(select, list) {
    const selected = select.value;
    select.replaceChildren(...list.map(([id,title])=>new Option(title,id)));
    if (list.some(([id])=>id===selected)) select.value=selected;
  }
  function setup() {
    const phone = window.hbDecoder[device.value];
    choices(study, Object.entries(sessions).filter(([k])=>phone[k]));
    choices(metric, Object.entries(metrics).filter(([k])=>mode.value!=='full'||k==='native'));
    render();
  }
  function render() {
    const dataset = window.hbDecoder[device.value][study.value];
    const k = metric.value, m = mode.value, apple = device.value.startsWith('iphone');
    const d = dataset.modes[m], trials=d[k];
    const isRate=k==='rate', pct=k==='costly', unit=pct?'%':isRate?'':' ms';
    const max = Math.max(...trials.flat(), .001);
    const bars=get('bars'), table=get('trials');
    bars.replaceChildren();
    table.replaceChildren();
    const head=table.createTHead().insertRow(), body=table.createTBody();
    for (const name of ['Video path','Run 1','Run 2','Run 3']) {
      const th=document.createElement('th');
      th.textContent=name;
      th.scope='col';
      head.append(th);
    }
    const labels=['Direct','RGB copy'], scores=labels.map((_,i)=>med(trials.map(r=>r[i])));
    const format=x=>x.toFixed(isRate||pct?2:3);
    for (const [i,name] of labels.entries()) {
      const bar=document.createElement('div'), track=document.createElement('div');
      const fill=document.createElement('i'), value=document.createElement('strong');
      const selected=isRate ? Math.max(...scores) : Math.min(...scores);
      bar.className='blend-row'+(scores[i]===selected?' selected':'');
      fill.style.width=(100*scores[i]/max)+'%';
      track.append(fill);
      value.textContent=format(scores[i])+unit;
      bar.append(name,track,value);
      bars.append(bar);
      const row=body.insertRow();
      for(const cell of [name,...trials.map(r=>format(r[i]))]) row.insertCell().textContent=cell;
    }
    const delta=scores[1]-scores[0];
    const summary = isRate ? 'Playback targets 30 updates/s. The device may finish an update before the screen presents it.' :
      pct ? 'Share of requests whose duration exceeded one source frame period.' :
      Math.abs(delta)<.0005 ? 'Both medians round to the same duration.' :
      'Direct took '+format(Math.abs(delta))+' ms '+(delta>0?'less':'more')+' per '+(k==='update'||k==='update95'?'video update':'frame')+
      ' ('+(100*Math.abs(delta)/scores[1]).toFixed(1)+'% '+(delta>0?'lower':'higher')+').';
    get('delta').textContent=summary;
    const range=apple ? 'Metal GPU time through the texture write' : 'CPU submission through glFinish before the surface swap';
    const description = k==='native' ? range+'. Both renderers processed the same decoded frame in shuffled order. Excludes decoding, Dart and Flutter composition.' :
      k==='span'||k==='raster' ? 'Flutter timings from an independently animated overlay during playback. Frame span ends at raster finish. Native video work runs separately. These counters cannot isolate the cost of the filter.' :
      'Time from the Dart request to the native result, including decoder waits and texture handoff. '+(apple?'The GPU completed its write before the callback.':'The surface swap queues work and may return before GPU completion.');
    get('note').textContent=description+' '+(m==='compact'?'Flutter scales a filtered 240 × 135 texture to display size.':'The output texture is 1920 × 1080.')+
      (study.value==='stratified'?' Sparse sampling can shimmer on fine patterns.':'')+
      ' Compare within one session. Android and iOS use different timers.';
    const [peak,mean,large]=d.quality;
    const slot = runs => [0,1].map(i=>med(runs.map(r=>r[i])).toFixed(3)).join(' / ');
    const firstCount=d.directFirstCount.reduce((a,b)=>a+b,0);
    get('order').textContent='Native render by draw order, in ms (direct / RGB copy). When drawn first, '+slot(d.first)+
      '. When drawn second, '+slot(d.second)+'. Direct ran first on '+firstCount+' of 324 frames. '+
      'Each comparison uses different frames assigned at random. The playback trials ran each path on its own.';
    get('quality').textContent='Hardware decoder · '+dataset.decoder+'. Across five native frame checks, peak and mean absolute RGB differences from the copy path were '+peak+' and '+mean.toFixed(3)+' out of 255. '+large.toFixed(4)+'% of channels differed by more than four levels. '+
      'The Flutter readback check compared coarse color blocks with an independent reference. Its mean difference was '+d.screen.toFixed(2)+' levels.'+
      (dataset.thermal.some(t=>t>0)?' The device reported thermal states '+dataset.thermal.join(', ')+'.':'');
    get('file').href=root+device.value+'-'+study.value+'.json';
  }
  for (const s of [device,mode]) s.addEventListener('change',setup);
  for (const s of [study,metric]) s.addEventListener('change',render);
  setup();
})();
