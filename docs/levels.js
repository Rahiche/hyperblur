(() => {
  'use strict';
  const $ = id => document.getElementById(id);
  const view = $('screen'), ctx = view.getContext('2d', {alpha:false});
  const el = () => document.createElement('canvas');
  const scene = el(), layer = el(), direct = el();
  const {sin,cos,sqrt,exp,PI,max,min,round,abs} = Math;
  const clamp = (v,a,b) => max(a,min(v,b));
  const cx = scene.getContext('2d',{willReadFrequently:true});
  let w,h,X,Y,source,levels,count=5,mode='glass',s=72,split=.5;
  let px=.53,py=.50,clock=0,phase=0,playing=false,dirty=true,prepared=NaN;
  const limit = () => ({4:4,5:2,7:1})[count];
  // Original vector backgrounds rendered at the requested physical dimensions.
  function artwork() {
    const c=cx;
    c.save();
    c.scale(w/960,w/960);
    const rect=(x,y,a,b,color)=>{c.fillStyle=color;c.fillRect(x,y,a,b);};
    function disk(x,y,r,color) {
      c.beginPath(); c.arc(x,y,r,0,2*PI); c.fillStyle=color; c.fill();
    }
    function text(label,x,y,font,color) {
      c.font=font;c.fillStyle=color;c.fillText(label,x,y);
    }
    if($('art').value==='mountain') {
      const sky=c.createLinearGradient(0,0,0,440);
      sky.addColorStop(0,'#07576f'); sky.addColorStop(.43,'#4ebcbd');
      sky.addColorStop(.74,'#f7d59c'); sky.addColorStop(1,'#ffe2b1');
      rect(0,0,960,540,sky);
      disk(641,215,159,'#ff6538');
      for(let j=0;j<19;j++) {
        const y=j*6+12, d=sqrt(159**2-y*y);
        rect(641-d,215+y,d*2,1+j*.19,'#ffc48b');
      }
      for(let j=0;j<3;j++){
        const a=96+j*212,b=82+j*22;
        for(let k=0;k<5;k++)rect(a+14*sin(k+3*j),b+k*3,102+43*cos(k+j),1,'#e6ffe785');
      }
      function mountain(points,ink,j) {
        c.beginPath();c.moveTo(0,550);
        for(let k=0;k<points.length-1;k++){
          const [x0,y0]=points[k], [x1,y1]=points[k+1];
          for(let x=x0;x<x1;x+=2){
            const rough=sin(x*.12+j)*2.5+sin(.51*x+j)*1.8+sin(.79*x)*1.4;
            c.lineTo(x,y0+(y1-y0)*(x-x0)/(x1-x0)+rough);
          }
        }
        c.lineTo(960,550);c.closePath();c.fillStyle=ink;c.fill();
      }
      mountain([[0,230],[123,204],[240,252],[308,218],[349,242],[398,192],[492,238],[614,179],[710,263],[834,171],[960,247]],'#817d91',1);
      mountain([[0,171],[92,268],[128,243],[244,308],[323,229],[464,312],[557,261],[639,306],[754,252],[842,283],[960,202]],'#385373',2);
      mountain([[0,226],[110,255],[197,293],[309,326],[380,319],[515,360],[723,304],[802,320],[960,241]],'#153b57',3);
      rect(0,355,960,185,'#298492');
      for(let j=0;j<200;j++) {
        const x=(j*89.7)%1000, y=356+((j*61.7)%185);
        rect(x,y,24+19*sin(j*5),1.3,j%3===0?'#8bcdbc':'#1b637e');
        rect(636+sin(j*2.7)*(y-300)*.43,y,20+14*sin(j),1.7,'#ffad6f');
      }
      mountain([[0,276],[95,306],[201,391],[351,406],[518,461],[640,504],[829,542],[960,552]],'#062636',4);
      mountain([[0,565],[392,523],[520,545],[698,468],[771,408],[850,390],[960,310]],'#071d2d',5);
      for(let j=0;j<76;j++){
        const x=j<40?j*6:960-(j-40)*5.5;
        const y=j<40?285+x*.52:300+(960-x)*.63;
        const ht=(.5+.5*sin(j*17.4))*(j<40?91:64)+24;
        for(let t=0;t<5;t++){
          const off=t*ht*.145;
          c.beginPath();c.moveTo(x,y+off-ht);c.lineTo(x-ht*(.06+.016*t),y+off-ht*.57);
          c.lineTo(x+ht*(.06+.016*t),y+off-ht*.57);c.fillStyle='#062334';c.fill();
        }
      }
      text('SOLSTICE',39,487,'bold 60px system-ui','#ffe8b7');
      text('46° 31′ N    /    12° 03′ E',43,513,'bold 13px monospace','#8bdcca');
      text('01     /     MIDSUMMER',39,43,'bold 14px monospace','#dbf7dd');
      for(let i=0;i<7;i++){
        const x=225+i*24, y=117+17*sin(i*.7);
        c.beginPath();c.moveTo(x-9,y-2);c.quadraticCurveTo(x-3,y-2,x,y+4);
        c.quadraticCurveTo(x+4,y-3,x+10,y-5);c.lineWidth=2;c.strokeStyle='#08455c';c.stroke();
      }
    }else if($('art').value==='tiles'){
      const palette=['#fb643b','#273c76','#e5eadc','#ffbc42','#137762','#1b202e'];
      for(let j=0;j<5;j++)for(let i=0;i<9;i++){
        const k=j*9+i,x=108*i,y=108*j;
        rect(x,y,108,108,palette[(k*5+j)%6]);c.save();c.beginPath();c.rect(x,y,108,108);c.clip();
        disk(x+108*(k%2),y+108*(j%2),103,palette[(k+j*2+3)%6]);
        if(k%3===2)disk(x+54,y+54,31,'#f9efcd');
        if(k%3===1)for(let a=0;a<13;a++)rect(x+8*a,y,3,108,'#0d1625');
        c.restore();
      }
    }else{
      rect(0,0,960,540,'#141b26');
      c.save();c.resetTransform();
      for(let i=0;i<w;i+=32) rect(i,0,1,h/2,'#fff');
      for(let i=0;i<w;i+=4) rect(i,h/2,2,h/2,'#f07458');
      for(let i=0;i<h;i+=5) rect(w/2,i,w/2,1,'#68ffd6');
      c.restore();
    }
    c.restore();
  }

  // Dense non-overlapping tiles, plus two cells of clamped input on each edge.
  function setup() {
    w=Number($('resolution').value); h=w*9/16;
    scene.width=view.width=w;scene.height=view.height=h;
    X=Math.ceil(w/32)+4;Y=Math.ceil(h/32)+4;
    layer.width=direct.width=X;layer.height=direct.height=Y;
    artwork();
    const pixels=cx.getImageData(0,0,w,h).data;
    source=new Float64Array(X*Y*3);
    for(let j=0;j<Y;j++)for(let i=0;i<X;i++){
      let r=0,g=0,b=0;
      for(let y=0;y<32;y++){
        const row=w*clamp((j-2)*32+y,0,h-1);
        for(let x=0;x<32;x++){
          const a=4*(row+clamp((i-2)*32+x,0,w-1));
          r+=pixels[a];g+=pixels[a+1];b+=pixels[a+2];
        }
      }
      const k=3*(j*X+i);
      source[k]=r/1024;source[k+1]=g/1024;source[k+2]=b/1024;
    }
    buildBank();
  }
  function filter(taps) {
    let a=source;
    for(let axis=0;axis<2;axis++) {
      const b=new Float64Array(a.length);
      for(let j=0;j<Y;j++)for(let i=0;i<X;i++) {
        const k=3*(j*X+i);
        for(let t=-11;t<=11;t++) {
          const p=3*(axis?clamp(j+t,0,Y-1)*X+i:j*X+clamp(i+t,0,X-1));
          const weight=taps[abs(t)];
          b[k]+=a[p]*weight;b[k+1]+=a[p+1]*weight;b[k+2]+=a[p+2]*weight;
        }
      }
      a=b;
    }
    return a;
  }
  const gaussian=()=>$('family').value==='gaussian';
  function exact(sigma) {
    const phases=gaussian()?1:4;
    let lo=0,hi=1;
    const t=new Float64Array(12),z=new Float64Array(4);
    for(let step=0;step<48;step++) {
      const m=(lo+hi)/2;z.fill(0);
      for(let j=0;j<12;j++){
        t[j]=exp(-m*j*j);z[j%phases]+=t[j];if(j)z[(12-j)%phases]+=t[j];
      }
      let v=0;
      for(let j=0;j<12;j++){t[j]/=phases*z[j%phases];v+=2*j*j*t[j];}
      if(v<sigma*sigma/1024-.25)hi=m;else lo=m;
    }
    return t;
  }
  function mix(sigma) {
    let i=0;
    while(i<count-2 && levels[i+1].s<sigma)i++;
    const a=levels[i],b=levels[i+1];
    const t=round(255*(sigma*sigma-a.s*a.s)/(b.s*b.s-a.s*a.s))/255;
    const weights=exact(sigma);
    let error=0;
    for(let y=0;y<12;y++)for(let x=0;x<12;x++){
      const fit=(1-t)*a.taps[x]*a.taps[y]+t*b.taps[x]*b.taps[y];
      error+=abs(fit-weights[x]*weights[y])*(x?2:1)*(y?2:1);
    }
    return {a,b,t,weights,error:error*127.5};
  }
  function buildBank() {
    levels=(gaussian()?window.gaussianTables:window.blurTables)[count].map(row=>{
      const taps=row.map(n=>n/(1<<24));
      const v=taps.reduce((sum,t,i)=>sum+2*t*i*i,0);
      return {s:32*sqrt(v+.25),taps,field:filter(taps)};
    });
    const points=Array.from({length:301},(_,i)=>i+' '+(98-96*mix(48+i*56/300).error/limit()).toFixed(2));
    $('stroke').setAttribute('d','M'+points.join('L'));
    $('fill').setAttribute('d','M0 98L'+points.join('L')+'L300 98Z');
    $('bound').textContent='≤ '+limit()+' / 255';
    $('scale').textContent='The dashed top line marks '+limit()+' out of 255. The dot follows the selected width.';
    prepared=NaN;dirty=true;
  }
  function pack(target,values) {
    const c=target.getContext('2d'),data=c.createImageData(X,Y);
    for(let j=0;j<X*Y;j++) {
      for(let i=0;i<3;i++)data.data[4*j+i]=values[3*j+i];
      data.data[4*j+3]=255;
    }
    c.putImageData(data,0,0);
  }
  function prepare() {
    const {a,b,t,weights,error}=mix(s);
    const blended=new Float64Array(source.length);
    for(let i=0;i<source.length;i++)blended[i]=a.field[i]+t*(b.field[i]-a.field[i]);
    if(mode!=='glass'){
      const ref=filter(weights);
      if(mode==='error'){
        for(let i=0;i<ref.length;i++)blended[i]=abs(ref[i]-blended[i])*32;
      }else pack(direct,ref);
    }
    pack(layer,blended);
    $('sigma').textContent=s.toFixed(1);
    $('mix').textContent=a.s.toFixed(1)+' px · '+round((1-t)*100)+'%  /  '+b.s.toFixed(1)+' px · '+round(t*100)+'%';
    $('value').textContent=error.toFixed(2)+' / 255';
    const x=300*(s-48)/56;
    $('cursor').setAttribute('d','M'+x+' 0V100');
    $('point').setAttribute('cx',x);$('point').setAttribute('cy',98-96*error/limit());
    prepared=s;
  }
  // A Cassini oval has one or two closed components depending on separation.
  function drops(time) {
    const path=new Path2D(),glints=new Path2D(),k=w/960;
    const a=185+50*sin(time*1.53), r=94+2*cos(time*2.3);
    const aa=a*a,bb=r*sqrt(4*aa+r*r);
    const right=sqrt(aa+bb),left=sqrt(max(0,aa-bb));
    const ang=.21*sin(time*.8)-.2;
    for(let sign=1;sign>=(left>0?-1:1);sign-=2){
      const lo=left>0?left:-right;
      for(let j=0;j<240;j++){
        const x=sign*(lo+(right-lo)*(.5-.5*cos(PI*j/120)));
        const y=(j<120?-1:1)*sqrt(max(0,sqrt(4*aa*x*x+bb*bb)-aa-x*x));
        const sx=px*w+k*(x*cos(ang)-y*sin(ang));
        const sy=py*h+k*(x*sin(ang)+y*cos(ang));
        if(!j)path.moveTo(sx,sy);else path.lineTo(sx,sy);
        if(j===38||j===154)glints.moveTo(sx,sy);
        if((j>38&&j<52)||(j>154&&j<161))glints.lineTo(sx,sy);
      }
      path.closePath();
    }
    return {path,glints};
  }
  const expand=field=>ctx.drawImage(field,-64,-64,32*X,32*Y);
  function draw() {
    if(prepared!==s)prepare();
    const k=w/960;
    ctx.imageSmoothingEnabled=true;ctx.imageSmoothingQuality='low';
    if(mode==='error'){expand(layer);return;}
    if(mode==='split'){
      const x=round(split*w);
      expand(layer);ctx.save();ctx.beginPath();ctx.rect(0,0,x,h);ctx.clip();expand(direct);ctx.restore();
      ctx.fillStyle='#fff';ctx.fillRect(x-k,0,2*k,h);
      ctx.beginPath();ctx.arc(x,h/2,18*k,0,2*PI);ctx.fill();
      ctx.fillStyle='#122334';ctx.font='bold '+(22*k)+'px system-ui';ctx.textAlign='center';
      ctx.fillText('↔',x,h/2+7*k);
      return;
    }
    ctx.drawImage(scene,0,0);
    const {path,glints}=drops(clock);
    ctx.save();ctx.lineWidth=k*5;ctx.shadowColor='#00152680';ctx.shadowBlur=22*k;
    ctx.shadowOffsetY=9*k;ctx.strokeStyle='#06263560';ctx.stroke(path);ctx.restore();
    ctx.save();ctx.clip(path);expand(layer);
    const sheen=ctx.createLinearGradient(0,py*h-140*k,0,py*h+150*k);
    sheen.addColorStop(0,'#ffffff60');sheen.addColorStop(.4,'#d7ffff0d');
    sheen.addColorStop(.67,'#04275d18');sheen.addColorStop(.92,'#49cdec36');sheen.addColorStop(1,'#ffffff88');
    ctx.fillStyle=sheen;ctx.fill(path);ctx.lineWidth=16*k;ctx.strokeStyle='#eaffff28';ctx.stroke(path);
    ctx.restore();ctx.lineWidth=2*k;ctx.strokeStyle='#f1ffffb5';ctx.stroke(path);
    ctx.lineWidth=4*k;ctx.lineCap='round';ctx.strokeStyle='#fff';ctx.stroke(glints);
  }
  function frame(ts) {
    const dt=min(.1,(ts-last)/1000);
    last=ts;
    if(playing) {
      clock+=dt;phase+=dt*.78;
      s=round(10*(76+28*sin(phase)))/10;
      $('radius').value=s;
      dirty=true;
    }
    if(dirty){draw();dirty=false;}
    if(playing)request();
  }
  let last=0,pending=false;
  function request(){
    if(!pending){
      pending=true;
      requestAnimationFrame(ts=>{pending=false;frame(ts);});
    }
  }
  function refresh(){dirty=true;request();}
  function play(enable) {
    playing=enable;
    $('play').textContent=playing?'Pause':'Animate';
    last=performance.now();
    if(enable){phase=Math.asin(clamp((s-76)/28,-1,1));request();}
  }
  $('play').onclick=()=>play(!playing);
  $('radius').oninput=e=>{play(false);s=Number(e.target.value);refresh();};
  $('family').onchange=()=>{buildBank();refresh();};
  $('resolution').onchange=$('art').onchange=()=>{setup();refresh();};
  function toggle(group,select) {
    for(const b of $(group).querySelectorAll('button')){
      b.onclick=()=>{
        for(const item of $(group).querySelectorAll('button'))item.setAttribute('aria-pressed',String(item===b));
        select(b.dataset);refresh();
      };
    }
  }
  toggle('levels',d=>{count=Number(d.level);buildBank();});
  toggle('modes',d=>{
    mode=d.mode;prepared=NaN;
    $('legend').textContent=({glass:'Fitted glass',split:'Direct  ←  |  →  Fitted',error:'Absolute RGB error ×32'})[mode];
    $('hint').textContent=({glass:'· Drag or use arrow keys',split:'· Drag to compare',error:'· Before screen rounding'})[mode];
    view.style.cursor=mode==='split'?'ew-resize':mode==='glass'?'grab':'default';
    view.style.touchAction=mode==='error'?'auto':'none';
    view.setAttribute('aria-label',$('legend').textContent+' '+$('hint').textContent);
  });
  function move(x,y) {
    if(mode==='glass'){px=clamp(x,0,1);py=clamp(y,0,1);}
    if(mode==='split')split=clamp(x,0,1);
    refresh();
  }
  function pointer(e) {
    const b=view.getBoundingClientRect();
    move((e.clientX-b.left)/b.width,(e.clientY-b.top)/b.height);
  }
  view.onpointerdown=e=>{if(mode!=='error'){view.setPointerCapture(e.pointerId);pointer(e);}};
  view.onpointermove=e=>{if(view.hasPointerCapture(e.pointerId))pointer(e);};
  view.onkeydown=e=>{
    const delta=({ArrowRight:[.025,0],ArrowLeft:[-.025,0],ArrowDown:[0,.04],ArrowUp:[0,-.04]})[e.key];
    if(delta&&mode!=='error'){e.preventDefault();move((mode==='glass'?px:split)+delta[0],py+delta[1]);}
  };
  setup();refresh();play(!matchMedia('(prefers-reduced-motion: reduce)').matches);
})();
