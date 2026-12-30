(() => {
  'use strict';
  const get = id => document.getElementById('playback-'+id);
  const phone=get('device'), mode=get('mode'), study=get('study'), metric=get('metric');
  const studies={player:'video_player · first session',repeat:'video_player · repeat',trace:'Stage breakdown · first','trace-repeat':'Stage breakdown · repeat'};
  const labels={serial:'On demand',ready:'Render early',ahead:'Decode early',serialCopy:'RGB copy',aheadCopy:'Early + RGB',wait:'GPU wait',waitCopy:'Wait + RGB'};
  const stats={update:'Video request · ms',tail:'Request p95 · ms',prep:'Earlier work · ms',span:'Flutter frame span · ms',span95:'Flutter span p95 · ms',raster:'Flutter raster · ms',raster95:'Raster p95 · ms',outside95:'Other frame time p95 · ms',rate:'Updates per second',gaps:'Gaps over 50 ms · %'};
  const stages={total:'Mean request · ms',codec:'Codec and signal · ms',latch:'Texture latch · ms',submit:'Draw submission · ms',swap:'Surface swap · ms',wait:'Extra GPU wait · ms',worker:'Worker dispatch · ms',main:'Return to main · ms',setup:'Surface setup · ms',other:'Remaining time · ms'};
  const notes={
    update:'Time from asking for the next frame to a native reply. Android may still have work queued on the GPU.',
    outside95:'For each Flutter frame we subtract the build and raster durations from vsync-to-raster span, then take the 95th percentile. This includes scheduling gaps and cannot isolate one particular wait.',
    tail:'Five percent of requests took roughly this long or longer.',
    prep:'One frame of work done before the normal request. It can overlap the request if the worker is busy. Zero means the method did no work in advance.',
    rate:'Target of 30 video updates per second, measured from replies. The screen can refresh at a different rate.',
    gaps:'Share of gaps between completed updates longer than one and a half video periods.',
    total:'Mean time from the request to the reply. The stage means partition this duration within a run.',
    codec:'Input queue, decoder wait and surface notification inside this request. Decode early moves these steps into earlier work.',
    latch:'Updating the decoder texture and verifying its timestamp.',
    submit:'CPU time issuing draw commands and checking errors. GPU execution can continue after submission.',
    swap:'Time in eglSwapBuffers. The platform can queue the buffer before drawing finishes.',
    wait:'The diagnostic paths call glFinish after the surface swap. Other paths only pay for the timing probe.',
    worker:'Delay from the platform thread to the serial video worker, including any unfinished preparation.',
    main:'Time waiting for the main thread after rendering or queuing the buffer.',
    setup:'Binding the current output surface and selecting the comparison path.',
    other:'Dart, platform messages and remaining time outside the timed native stages.'
  };
  function choices(control, options){
    const prev=control.value;
    control.replaceChildren(...Object.entries(options).map(([k,v])=>new Option(v,k)));
    if(Object.hasOwn(options,prev))control.value=prev;
  }
  function setup(){
    const sessions=window.hbPlayback[phone.value];
    choices(study,Object.fromEntries(Object.entries(studies).filter(([k])=>sessions[k])));
    choices(metric,study.value.startsWith('trace')?{...stats,...stages}:stats);
    render();
  }
  function render(){
    const set=window.hbPlayback[phone.value][study.value], values=set.modes[mode.value];
    const key=metric.value, mean=Object.hasOwn(stages,key), unit=key==='rate'?'':key==='gaps'?'%':' ms';
    const format=x=>x.toFixed(key==='rate'||key==='gaps'?2:3);
    const bars=get('bars'), table=get('table');
    bars.replaceChildren();
    table.replaceChildren();
    const head=table.createTHead().insertRow(), body=table.createTBody();
    for (const name of ['Path','1','2','3','4']) {
      const th=document.createElement('th');th.scope='col';th.textContent=name;head.append(th);
    }
    const high=Math.max(.001,...Object.values(values).flatMap(v=>v[key]));
    for (const [id,measure] of Object.entries(values)){
      const r=measure[key], sorted=[...r].sort((a,b)=>a-b);
      const x=mean?r.reduce((a,b)=>a+b,0)/4:(sorted[1]+sorted[2])/2;
      const bar=document.createElement('div'), track=document.createElement('div');
      const fill=document.createElement('i'), n=document.createElement('strong');
      bar.className='blend-row'+(id==='ready'||(!values.ready&&id==='serial')?' selected':'');
      fill.style.width=(100*x/high)+'%';track.append(fill);
      n.textContent=format(x)+unit;
      bar.append(labels[id],track,n);
      bars.append(bar);
      const tr=body.insertRow();
      for(const c of [labels[id],...r.map(format)])tr.insertCell().textContent=c;
    }
    get('summary').textContent=(mean?'Mean across four equal-sized rounds':'Median of four round results')+' · '+(mode.value==='panel'?'1920 × 1080 output':'240 × 135 texture enlarged by Flutter');
    get('note').textContent=(notes[key]||'Flutter timing for the moving overlay and texture. This can overlap decoding and GPU work. Frame span runs from vsync to raster finish.')+' These measurements end before physical display presentation.';
    get('caveat').textContent='Each round includes 112 measured requests per path. '+(set.mae!=null?'Every filtered probe passed. The largest mean difference from the independent reference was '+set.mae.toFixed(2)+' color levels across 24 blocks. ':'Stage timings include the profiler. The player trials run separately. ' )+'Reported thermal states were '+set.thermal.join(', ')+'.';
    get('file').href='https://github.com/Rahiche/hyperblur/blob/main/benchmarks/results/video-playback/'+phone.value+'-'+study.value+'.json';
  }
  for(const select of [phone,study])select.addEventListener('change',setup);
  for(const select of [mode,metric])select.addEventListener('change',render);
  setup();
})();
