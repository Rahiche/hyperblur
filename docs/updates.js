// The two timings are independently measured, including the final 4K draw.
(() => {
  const byId = id => document.getElementById(id);
  const axis = byId('pan-axis'), step = byId('pan-step');
  const ms = us => (us/1000).toFixed(3);
  const names = {
    strip: 'Shared strips', slide: 'Two images', exact: 'Fresh integer',
    scroll: 'Fresh bilinear', minimax: 'Sparse minimax'
  };
  function show() {
    const vertical = axis.value === 'vertical';
    const d = Number(step.value);
    const row = window.blurUpdates[axis.value][d];
    const cpu = window.blurUpdates.cpu[axis.value][d];
    const r = d <= 16 ? d : d - 32;
    const n = Math.abs(r);
    const count = vertical ? 67 : 120;
    byId('pan-query').textContent = (100*(32+(count-1)*n)/(32*count)).toFixed(1) + '%';
    byId('pan-detail').textContent = (r > 0 ?
      'Read the last ' + n : 'Advance a tile and read the first ' + n) +
      (vertical ? (n===1?' row':' rows') : (n===1?' column':' columns')) +
      ' of each block. Rebuild one boundary block per line.';
    const canvas = byId('pan-pattern');
    const ctx = canvas.getContext('2d');
    ctx.fillStyle = '#192e47';
    ctx.fillRect(0,0,canvas.width,canvas.height);
    const w = canvas.width/12, h = canvas.height/4;
    for(let y=0;y<4;y++) for(let x=0;x<12;x++){
      const edge = vertical ? y===(r>0?0:3) : x===(r>0?0:11);
      ctx.fillStyle = edge?'#ffb88a':'#71e1df';
      const pixels = edge?32:n;
      const offset = r>0 ? 32-pixels : 0;
      ctx.fillRect(x*w+(vertical?0:offset*w/32), y*h+(vertical?offset*h/32:0),
        vertical?w:w*pixels/32,vertical?h*pixels/32:h);
      ctx.strokeStyle = '#0c1626';
      ctx.lineWidth = 1.5;
      ctx.strokeRect(x*w,y*h,w,h);
    }
    const body = byId('pan-rows');
    body.replaceChildren();
    for(const [key, label] of Object.entries(names)){
      const tr = document.createElement('tr');
      if(key==='strip') tr.className='focus';
      for(const value of [label,ms(row[key][0]),ms(row[key][1])]){
        const td = document.createElement('td');
        td.textContent=value;
        tr.append(td);
      }
      body.append(tr);
    }
    const change=100*(1-row.strip[1]/row.slide[1]);
    byId('pan-diff').textContent = 'For this step, shared strips took ' +
      Math.abs(change).toFixed(1) + '% ' + (change>=0?'less':'more') +
      ' GPU time than the two-image method, including the draw.';
    byId('pan-cpu').textContent = cpu ? 'One M3 CPU thread · 4K with drawing. Shared strips took ' +
      ms(cpu[2])+' ms, fresh dense blur '+ms(cpu[0])+' ms and sparse bit reversal '+ms(cpu[1])+' ms.' :
      'No CPU measurement at this distance. Choose 1, 4, 8, 16 or 31 pixels.';
  }
  axis.addEventListener('change',show);
  step.addEventListener('change',show);
  show();
})();
