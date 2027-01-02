
const $=id=>document.getElementById(id), N=96, titles={gauss:"Gaussian",default:"HyperBlur Default",a_4_8:"HyperBlur · finer grid",tier3:"Studio Speed",ass0:"libass",ass384:"libass",skip:"Point sampling"};
let scene="neon",side=[],data={},loaded=false,gen=0,clock=0,last=0,slow=false,src=false,playing=true,frame=0,choice="",opened=false;
const panes=Array.from(document.querySelectorAll(".pane")),ctx=[$("A"),$("B")].map(c=>c.getContext("2d",{alpha:false}));
function show(){
 if(!loaded)return;
 const u=clock%(2*(N-1));frame=Math.round(Math.min(u,2*(N-1)-u));
 for(let i=0;i<2;i++){let img=src?data.source[0]:data[side[i]][frame];ctx[i].drawImage(img,src&&scene!=="sweep"?frame:0,0,896,480,0,0,896,480);}
 $("pos").value=frame;$("readout").textContent="σ "+(scene==="sweep"?24+.5*frame:32);
}
function pressed(button,val){button.setAttribute("aria-pressed",String(val))}
function labels(){
 ["A","B"].forEach((k,i)=>$("tag"+k).textContent=src?"Original":k+(opened?"  ·  "+titles[side[i]]:""));
 $("reveal").textContent=opened?"Shuffle again":"Reveal";
 $("details").textContent=opened?(choice==="tie"?"No difference spotted.":choice?"You preferred "+titles[side[choice==="A"?0:1]]+".":"A is "+titles[side[0]]+". B is "+titles[side[1]]+"."):"";
 for(let el of document.querySelectorAll("[data-pick]")) pressed(el,choice===el.dataset.pick);
 pressed($("src"),src);pressed($("slow"),slow);
}
function play(value){playing=value;$("play").textContent=value?"Pause":"Play";last=0}
function zoom(pane){let enable=pane&&!$("pair").classList.contains("single");$("pair").classList.toggle("single",!!enable);panes.forEach(p=>p.classList.toggle("visible",enable&&p===pane));}
async function load(){
 const id=++gen;loaded=false;data={};opened=false;src=false;choice="";zoom(null);
 $("status").hidden=false;$("status").textContent="Preparing both views…";
 for(let el of document.querySelectorAll("[data-scene]"))pressed(el,scene===el.dataset.scene);
 $("test").options[2].disabled=scene==="sweep";
 if(scene==="sweep"&&$("test").value==="tier3")$("test").value="default";
 const label=$("test").value==="ass"?(scene==="sweep"?"ass384":"ass0"):$("test").value;
 side=["gauss",label];if(crypto.getRandomValues(new Uint8Array(1))[0]&1)side.reverse();labels();
 let images={};const jobs=[];
 for(let a of [...side,"source"]){images[a]=[];for(let i=0;i<(a==="source"?1:N);i++)jobs.push([a,i]);}
 let done=0;
 async function worker(){while(id===gen&&jobs.length){const [a,i]=jobs.shift();let img=new Image();img.src="assets/"+scene+"/"+a+"/"+i+".png";await img.decode();if(id!==gen)return;images[a][i]=img;done++;if(done%24===0)$("status").textContent="Preparing both views · "+Math.round(done*100/(2*N+1))+"%";}}
 try{await Promise.all(Array.from({length:8},worker));}catch(e){if(id===gen)$("status").textContent="Couldn’t load the frames. Select another comparison.";return;}
 if(id!==gen)return;data=images;loaded=true;clock=0;$("status").hidden=true;play(true);show();
}
function animate(t){if(loaded&&playing){if(last)clock+=(t-last)*(slow?.03:.06);show();last=t}requestAnimationFrame(animate)}
for(let el of document.querySelectorAll("[data-scene]"))el.onclick=()=>{scene=el.dataset.scene;load()};
$("test").onchange=load;$("play").onclick=()=>play(!playing);
$("pos").oninput=()=>{play(false);clock=+$("pos").value;show()};
$("slow").onclick=()=>{slow=!slow;labels()};
$("src").onclick=()=>{src=!src;labels();show()};
for(let el of document.querySelectorAll("[data-pick]"))el.onclick=()=>{if(!loaded)return;choice=el.dataset.pick;opened=true;src=false;labels();show()};
$("reveal").onclick=()=>{if(opened){load();return}opened=true;src=false;labels();show()};
panes.forEach(p=>p.onclick=()=>zoom(p));
document.addEventListener("keydown",e=>{if(e.target.tagName==="SELECT")return;if(e.code==="Space"){e.preventDefault();play(!playing)}if(e.key==="Escape")zoom(null);if(["ArrowLeft","ArrowRight"].includes(e.key)){e.preventDefault();play(false);clock=Math.max(0,Math.min(N-1,frame+(e.key==="ArrowLeft"?-1:1)));show()}});
load();requestAnimationFrame(animate);

