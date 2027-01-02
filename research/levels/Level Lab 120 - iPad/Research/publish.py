"""Offline reader. Regenerate from the notes and CSVs. Requires Python Markdown."""
from pathlib import Path
import markdown,csv
base=Path(__file__).resolve().parent
def rows(path):
 with (base/path).open() as f:return list(csv.DictReader(f))
def md(s):
 return markdown.markdown(s,extensions=['tables','fenced_code']).replace('<table>','<div class="scroll"><table>').replace('</table>','</table></div>')
def section_text(name):return md((base/(name+'.md')).read_text())
def live():
 s='''### Live 4K on the same device

These are measured rates with three slots, a 3840 × 2160 output texture, a 1040 × 585 working grid and a 2732 × 1536 drawable. Each launch measured two four-second blocks per mode. The first two launches changed format in sequence. The final two repeated the sampler with reversed ordering. Each test compares the two field counts within a single storage setting.

| Storage and sampling | Six, fps | Four, fps | Long intervals, six / four |
|---|---:|---:|---:|
'''
 for run,title in [('original','FP32'),('centered','Centered FP16'),('sampled','Fast, forward'),('sampledRev','Fast, reversed')]:
  path='../Live/Pad/'+run+'/summary.csv'
  b,a=rows(path)
  assert (a['levels'],b['levels'])==('6','4') and all(x['grid']=='1040' and x['width']=='3840' and x['blocks']=='2' for x in (a,b))
  s+=f"| [{title}]({path}) | {float(a['fps']):.2f} | {float(b['fps']):.2f} | {a['long']} / {b['long']} |\n"
 return md(s+'\nIn Level Probe, select **4K demo** and use **Field storage** in the grid menu. The app animates photographs. No video decoding is included. GPU intervals of concurrent frame commands may overlap. Use display timestamps for throughput and the serial experiment for isolated GPU comparisons.')
def bars():
 q=rows('orders.csv')
 html='<figure class="cal"><figcaption>Paired milliseconds saved by using four fields</figcaption><p>Left of zero favors six. Right favors four. Select a row to inspect the two launch orders.</p>'
 for w in ('2560','3840'):
  html+=f'<div class="bar legend"><span>{w} wide</span><span class="axis"><span>−1.4 ms</span>0<span>+1.4 ms</span></span><span>Saving</span></div>'
  for r in q:
   if r['width']!=w:continue
   v=float(r['paired_ms']);t=abs(v)/1.4*50
   side='left' if v>=0 else 'right'
   col='#188165' if v>=0 else '#b65a29'
   html+=f'''<details><summary class="bar"><span>{r['grid']} px</span><span class="rail"><i style="{side}:50%;width:{t:.2f}%;background:{col}"></i></span><b>{v:+.4f}</b></summary><div>Predicted {float(r['predicted_ms']):+.4f} ms · Forward {float(r['first']):+.4f} ms · Reverse {float(r['reverse']):+.4f} ms · Chose {r['selected']} fields</div></details>'''
 return html+'</figure>'
top='''<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Four responses for a spatially varying blur · HyperBlur</title>
<style>
*{box-sizing:border-box}html{scroll-behavior:smooth}body{background:#fbfaf6;margin:0;color:#18282d;font:18px/1.64 Georgia,serif}
main,header{max-width:940px;margin:auto;padding:0 42px}header,nav,.scroll,.cal,figcaption,.hero,pre,footer{font:15px/1.48 -apple-system,BlinkMacSystemFont,"Helvetica Neue",sans-serif;font-variant-numeric:tabular-nums}
header{display:flex;align-items:center;gap:19px;flex-wrap:wrap;padding-top:27px;padding-bottom:22px;border-bottom:1px solid #c9d6d4}
header strong{margin-right:auto;letter-spacing:2px;font-size:13px}header a{text-decoration:none}
h1,h2,h3{font-family:-apple-system,BlinkMacSystemFont,sans-serif;line-height:1.1;letter-spacing:-.043em;color:#101d28;text-wrap:balance;margin:1.55em 0 .65em}
h1{font-size:clamp(34px,5.5vw,57px);margin:.7em 0 .4em}h2{font-size:33px}h3{font-size:25px;letter-spacing:-.024em}a{color:#08705d;text-underline-offset:3px}
p,li{max-width:79ch;overflow-wrap:anywhere}li{margin-bottom:11px}
.hero{background:#0b151c;color:#cee2e4;display:flex;justify-content:space-between;gap:20px;border-radius:12px;padding:19px 24px;margin:25px 0;flex-wrap:wrap}
.hero b{display:block;color:#70efc5;font-size:29px;letter-spacing:-1px}
figure{margin:24px 0}video{display:block;width:100%;aspect-ratio:2;border-radius:10px;background:#0a111b}figcaption{color:#455f61;margin-top:8px}
.scroll{overflow-x:auto;margin:16px 0}table{width:100%;border-collapse:collapse;white-space:nowrap;text-align:right}
th,td{padding:9px 12px 9px 0;border-bottom:1px solid #ccd6d3}th{color:#175445;font-size:14px}
th:first-child,td:first-child{text-align:left}tr:hover,summary:hover{background:#ebf3ed}
pre,.equation{max-width:100%;overflow:auto;border-left:3px solid #288973;padding:15px 18px;background:#edf2ee}
.equation{font-size:19px;line-height:1.7;text-align:center}
.cal{border:1px solid #cbd7cf;border-radius:12px;padding:18px 22px;background:#fffefa}
.cal figcaption{color:#173f37;font-size:18px;font-weight:700;margin:0}.cal p{font-size:14px;color:#40595c}
.bar{display:grid;grid-template-columns:80px 1fr 72px;align-items:center;column-gap:14px;padding:6px 0;cursor:pointer;border-bottom:1px solid #e5eae8}
.bar b{text-align:right}.bar.legend{font-size:13px;margin-top:12px;color:#46635f;cursor:default}.legend>span:last-child{text-align:right}
.rail{position:relative;height:14px;background:linear-gradient(90deg,transparent 49.8%,#aebbb9 50%,transparent 50.2%)}
.rail i{position:absolute;display:block;height:100%;min-width:1px}.axis{display:flex;justify-content:space-between}
details div{padding:12px;color:#33534b;background:#f0f5f1}summary::-webkit-details-marker{display:none}
section{border-top:1px solid #c5ccca;margin-top:48px;padding-top:8px}section h1{font-size:36px}
footer{padding:32px 0 60px;color:#46635f}
@media(max-width:610px){main,header{padding-left:17px;padding-right:17px}body{font-size:17px}header{gap:14px;font-size:14px}header strong{width:100%}.hero{gap:15px;font-size:13px;padding:15px}.hero b{font-size:24px}.cal{padding:12px}.bar{grid-template-columns:63px 1fr 60px;font-size:13px;gap:6px}.axis{font-size:11px}section h1{font-size:30px}}
@media print{body{background:white;font-size:11pt}main{max-width:none;padding:0}header,.cal p{display:none}a{color:inherit}h1,h2,h3{break-after:avoid}table,.cal,figure,pre{break-inside:avoid}.scroll{font-size:9pt}section{break-before:page}.hero{background:white;color:black;padding:0}.hero b{color:black}}
</style><body><header><strong>HYPERBLUR &nbsp; / &nbsp; iPAD STUDY</strong><a href="#proof">Proof</a><a href="#methods">Methods</a><a href="../Motion.html">12 vs 13 bits ↗</a></header><main>'''
story=section_text('Findings')
story=story.replace('<h3>What changes','''<div class="hero"><span><b>4 fields</b>Minimum in the continuous model</span><span><b>17.3% less</b>GPU time at 1080p · 1040 grid</span><span><b>39,424</b>Timed GPU commands</span></div><h3>What changes''')
story=story.replace('<h3>What reaches','''<figure><video controls muted playsinline preload="metadata" poster="../Live/Four.png" src="../Live/Four.mp4"></video><figcaption>Level Probe &nbsp; / &nbsp; One frame in flight, measured display timestamps at ⅛ speed. <a href="../Live/Four.mp4">Open movie</a></figcaption></figure><h3>What reaches''')
story=story.replace('<h3>Fair comparisons',bars()+'<h3>Fair comparisons')
s=top+story+section_text('Compact')+live()+section_text('Buffered')+'<section id="proof">'+section_text('Proof')+section_text('Storage')+'</section><section id="methods">'+section_text('Methods')+'</section><footer>Recorded measurements · <a href="../README.md">Instructions</a> · <a href="Results">Raw data</a> · <a href="../Motion.html">Frame pacing</a></footer></main></body></html>'
(base/'Study.html').write_text(s)
