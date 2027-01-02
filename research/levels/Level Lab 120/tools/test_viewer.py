import sys
pad='--ipad' in sys.argv
from playwright.sync_api import sync_playwright
from pathlib import Path
issues=[]
with sync_playwright() as p:
 b=p.chromium.launch(channel="chrome",headless=True)
 t=b.new_page(viewport={'width':1340,'height':1010})
 t.on("pageerror",lambda e:issues.append(str(e)))
 t.goto(Path('iPad.html' if pad else 'Motion.html').resolve().as_uri())
 t.wait_for_function('document.getElementById("movie").readyState>=2')
 t.evaluate('''()=>{const el=document.querySelector("video");el.pause();el.currentTime=0.12}''')
 t.wait_for_function('!document.querySelector("video").seeking')
 t.screenshot(path='iPadPreview.png' if pad else 'Preview.png')
 t.locator('[data-rate="2"]').click()
 t.wait_for_function('document.querySelector("video").playbackRate===2')
 t.locator('#restart').click()
 t.wait_for_function('document.querySelector("video").currentTime>0.06')
 t.locator('#play').click()
 assert t.evaluate('document.querySelector("video").paused')
 for o in t.locator('#run option').all():
  t.select_option('#run',o.get_attribute('value'))
  for u in t.locator('#grid option').all():
   t.select_option('#grid',u.get_attribute('value'))
   assert len(t.locator('#rows tr').all())==2
   t.select_option('#block',index=1)
   assert not any(x in t.locator('main').inner_text() for x in ('undefined','NaN','Infinity'))
 t.locator('#bars').hover()
 t.set_viewport_size({'width':393,'height':852})
 t.evaluate("window.scrollTo(0,0)")
 t.screenshot(path='mobile.png')
 assert t.evaluate('document.documentElement.scrollWidth')<=393
 assert not issues, issues
 b.close()
print('All workloads, playback controls and mobile layout passed')
