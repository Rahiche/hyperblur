// Direct double-precision implementation. The inputs are vertical bars so
// one row completely describes the full 1920x1080 image and every output.
(() => {
  'use strict';
  const $ = id => document.getElementById(id);
  const {outer, cases} = window.trackingCases;
  const taps = window.blurTables[5][0].map(x=>x/2**24);
  const center = 960, canvas = $('tracking-view'), ctx = canvas.getContext('2d');
  const filters = [null, 1/32, outer/2**24];

  function frame(index, shift) {
    const [phase,,edges] = cases[index], input = new Float64Array(1920);
    for (let j=0;j<edges.length;j+=2) {
      input.fill(255,center+edges[j]+shift,center+edges[j+1]+shift);
    }
    const rows = [input];
    // The nonzero bars have ample black margin. Out-of-bounds reads are zero.
    for (const a of filters) {
      const b=.1875-3*a;
      const w=a===null?[0,0,.25,.25]:[a,b,.25-b,.25-a];
      w.push(...w.slice().reverse());
      const coarse=new Float64Array(60), blurred=coarse.slice();
      for (let j=0;j<60;j++) {
        for (let k=-16;k<48;k++) coarse[j]+=(input[32*j+k]||0)*w[(16+k)>>3]/8;
      }
      for (let j=0;j<60;j++) {
        for (let k=-11;k<=11;k++) blurred[j]+=taps[Math.abs(k)]*(coarse[j+k]||0);
      }
      rows.push(input.map((_,i)=>{
        const pos=(i+.5)/32-.5, j=Math.floor(pos), t=pos-j;
        return (1-t)*(blurred[j]||0)+t*(blurred[j+1]||0);
      }));
    }
    return {x:center+phase+shift,rows};
  }
  const gray=v=>'rgb('+Array(3).fill(Math.round(v)).join(',')+')';
  function render(){
    const index=+$('tracking-case').value, shift=+$('tracking-shift').value;
    const ref=frame(index,0), view=frame(index,shift);
    $('tracked-pixels').textContent=shift+' px';
    const origin=center-canvas.width/2;
    view.rows.forEach((row,j)=>{
      const top=j*64;
      for(let x=0;x<canvas.width;x++){
        ctx.fillStyle=gray(row[x+origin]);ctx.fillRect(x,top,1,58);
      }
      const x=view.x-origin;
      ctx.fillStyle='#001c28';ctx.fillRect(x-2,top,5,58);
      ctx.fillStyle='#8de4ff';ctx.fillRect(x-1,top,3,58);
      if(j){
        const delta=Math.abs(ref.rows[j][ref.x]-row[view.x]);
        $('shift-'+j).textContent=delta.toFixed(2);
        $('chip-'+j).style.background='linear-gradient(to right,'+gray(ref.rows[j][ref.x])+' 50%,'+gray(row[view.x])+' 50%)';
      }
    });
  }
  $('tracking-shift').addEventListener('input',render);
  $('tracking-case').addEventListener('change',()=>{
    $('tracking-shift').value=cases[+$('tracking-case').value][1];
    render();
  });
  render();
})();
