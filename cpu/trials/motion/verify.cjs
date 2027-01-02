const cp=require('node:child_process'),fs=require('node:fs'),{pathToFileURL}=require('node:url');
const root=process.argv[2],doc=pathToFileURL(root+'/index.html').href;
const browser=cp.spawn('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',['--headless','--no-first-run','--disable-extensions','--disable-background-networking','--no-default-browser-check','--user-data-dir='+__dirname+'/testChrome','--remote-debugging-pipe','--window-size=1320,850','about:blank'],{stdio:['ignore','ignore','ignore','pipe','pipe']});
let buffer='',id=0,waiters=new Map();
browser.stdio[4].on("data",b=>{buffer+=b.toString();while(buffer.indexOf('\0')>=0){let n=buffer.indexOf('\0');let v=JSON.parse(buffer.slice(0,n));buffer=buffer.slice(n+1);if(waiters.has(v.id))waiters.get(v.id)(v.result);}});
let tab;function send(method,params={}){return new Promise(ok=>{waiters.set(++id,ok);browser.stdio[3].write(JSON.stringify({id,method,params,sessionId:tab})+'\0');});}
const delay=ms=>new Promise(r=>setTimeout(r,ms));
async function ev(expression){const r=await send("Runtime.evaluate",{expression,returnByValue:true});return r?.result?.value}
async function wait(){for(let i=0;i<100;i++){await delay(100);if(await ev("typeof loaded!=='undefined'&&loaded"))return}throw Error(await ev('document.body.innerText'))}
(async()=>{let targetId=(await send('Target.createTarget',{url:'about:blank'})).targetId;
tab=(await send('Target.attachToTarget',{targetId,flatten:true})).sessionId;
await send('Page.navigate',{url:doc});await wait();console.log(await ev('[frame,side,data.gauss.length]'));await delay(400);console.log(await ev('frame'));
fs.writeFileSync(__dirname+'/verified.png',Buffer.from((await send('Page.captureScreenshot')).data,'base64'));
for(let s of ['rail','library','sweep','neon']){await ev('document.querySelector("[data-scene='+s+']").click()');await wait();await ev('document.querySelector("[data-pick=tie]").click()');console.log(await ev('[scene,frame,opened,$("details").textContent]'))}
for(let i=0;i<5;i++){await ev('$("test").selectedIndex='+i+';$("test").onchange()');await wait();console.log(await ev('side'))}})().catch(err=>{console.error(err);process.exitCode=1}).finally(()=>browser.kill());
