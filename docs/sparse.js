// Independent CPU preview of the first/last fitted levels, no GPU timings.
(() => {
  'use strict';
  const $ = key => document.getElementById('sample-' + key);
  const view=$('view'), ctx=view.getContext('2d',{alpha:false});
  const W=1280, H=704, X=W/32+4, Y=H/32+4;
  const canvas=(w,h)=>Object.assign(document.createElement('canvas'),{width:w,height:h});
  const src=canvas(W,H), g=src.getContext('2d',{willReadFrequently:true});
  const grid=canvas(X,Y), gridCtx=grid.getContext('2d');
  const code=gridCtx.createImageData(X,Y);
  const clamp=(n,hi)=>Math.max(0,Math.min(hi,n));
  const mod=(x,d)=>((x%d)+d)%d;
  const rules={
    minimax:[[6,10,1,13,8,2,15,5,3,9,4,14,11,7,12,0],[0,15,6,9,3,12,5,10,13,2,11,4,14,1,8,7]],
    spectral:[[0,11,14,5,7,12,9,2,13,6,3,8,10,1,4,15],[0,11,7,12,9,2,14,5,1,10,6,13,8,3,15,4]],
    reverse:[[0,8,4,12,2,10,6,14,1,9,5,13,3,11,7,15],[0,3,1,2,12,15,13,14,4,7,5,6,8,11,9,10]]
  };
  function offset(x,y,i) {
    const v=mod(x*[37,101,53,73][i]+y*[59,29,113,47][i]+[5,17,83,131][i],251);
    return ((v*v+[23,37,47,53][i])%251)**2%251;
  }
  function indices(mode,x,y) {
    if (rules[mode]) {
      const [cols,phases]=rules[mode], a=phases[4*mod(x,4)+mod(y,4)];
      return cols.map((u,v)=>v*16+(u^a));
    }
    const stride=mode==='eight'?2:1;
    return Array.from({length:16/stride},(_,i)=>{
      const c=i%4,r=i>>2;
      const u=4*c+(stride*r+offset(x,y,c))%4;
      const v=4*stride*r+(stride*c+offset(y+67,x+97,r))%(4*stride);
      return 16*v+u;
    });
  }
  let pixels,request=0;
  async function load() {
    const id=++request, scene=$('scene').value;
    pixels=null;
    if (scene==='checks' || scene==='grid') {
      const img=g.createImageData(W,H);
      for(let y=0,i=0;y<H;y++) for(let x=0;x<W;x++,i+=4) {
        const lit=scene==='checks'? ((Math.floor(x/3)+Math.floor(y/5))%2===0) : (x%8<2 || y%8<2);
        img.data[i]=img.data[i+1]=img.data[i+2]=lit?255:0;
        img.data[i+3]=255;
      }
      g.putImageData(img,0,0);
    } else {
      const img=new Image();
      img.src='assets/'+scene+'.jpg';
      try {await img.decode();} catch {
        if(id===request) $('result').textContent='Photo unavailable. Try checks or grid.';
        return;
      }
      if(id!==request)return;
      g.drawImage(img,-48,-32);
    }
    pixels=g.getImageData(0,0,W,H).data;
    render();
  }
  function filter(field) {
    const taps=window.blurTables[5][+$('level').value].map(t=>t/16777216);
    const temp=new Float64Array(field.length);
    for(let y=0;y<Y;y++)for(let x=0;x<X;x++)for(let j=-11;j<=11;j++){
      const a=3*(y*X+x), b=3*(y*X+clamp(x+j,X-1));
      for(let c=0;c<3;c++)temp[a+c]+=taps[Math.abs(j)]*field[b+c];
    }
    field.fill(0);
    for(let y=0;y<Y;y++)for(let x=0;x<X;x++)for(let j=-11;j<=11;j++){
      const a=3*(y*X+x), b=3*(clamp(y+j,Y-1)*X+x);
      for(let c=0;c<3;c++)field[a+c]+=taps[Math.abs(j)]*temp[b+c];
    }
  }
  function present(values,left,right) {
    for(let i=0;i<X*Y;i++){
      for(let c=0;c<3;c++)code.data[i*4+c]=values[i*3+c];
      code.data[i*4+3]=255;
    }
    gridCtx.putImageData(code,0,0);
    ctx.save();
    ctx.beginPath();ctx.rect(left,0,right-left,H);ctx.clip();
    ctx.drawImage(grid,-64,-64,X*32,Y*32);
    ctx.restore();
  }
  function render() {
    if(!pixels)return;
    const mode=$('rule').value, shift=+$('shift').value, display=$('display').value;
    $('amount').textContent=shift+' px';
    const dense=new Float64Array(X*Y*3), sparse=new Float64Array(X*Y*3);
    const means=new Float64Array(256*3);
    for(let y=0;y<Y;y++)for(let x=0;x<X;x++){
      const index=(y*X+x)*3;
      for(let k=0;k<256;k++){
        const px=(x-2)*32+2*(k%16), py=(y-2)*32+2*(k>>4);
        const a=(clamp(px,W-1)+shift)%W, b=(clamp(px+1,W-1)+shift)%W;
        const u=W*clamp(py,H-1), v=W*clamp(py+1,H-1);
        for(let c=0;c<3;c++){
          const q=(pixels[(u+a)*4+c]+pixels[(u+b)*4+c]+pixels[(v+a)*4+c]+pixels[(v+b)*4+c])/4;
          means[3*k+c]=q;
          dense[index+c]+=q/256;
        }
      }
      const samples=indices(mode,x-2,y-2);
      for(const k of samples)for(let c=0;c<3;c++)sparse[index+c]+=means[k*3+c]/samples.length;
    }
    filter(dense);filter(sparse);
    const diff=sparse.map((q,i)=>q-dense[i]);
    let peak=0;
    for(let y=2;y<Y-2;y++)for(let i=3*(y*X+2);i<3*(y*X+X-2);i++)peak=Math.max(peak,Math.abs(diff[i]));
    if(display==='split') {
      present(dense,0,W/2);present(sparse,W/2,W);
      ctx.fillStyle='white';ctx.fillRect(W/2-1,0,2,H);
    } else if(display==='error')present(diff.map(v=>128+8*v),0,W);
    else {ctx.drawImage(src,-shift,0);ctx.drawImage(src,W-shift,0);}
    $('result').textContent='Peak grid difference '+peak.toFixed(2)+' / 255';
    $('legend').textContent=display==='split'?'Dense on left · selected sampler on right':
      display==='error'?'Signed difference ×8 · gray means zero':'Original crop';
  }
  $('scene').addEventListener('change',load);
  for(const id of ['rule','display','level'])$(id).addEventListener('change',render);
  $('shift').addEventListener('input',render);
  load();
})();
