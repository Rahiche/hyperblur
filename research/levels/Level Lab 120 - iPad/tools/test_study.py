from pathlib import Path
from playwright.sync_api import sync_playwright
from urllib.parse import urlsplit,unquote
issues=[]
with sync_playwright() as p:
 b=p.chromium.launch(channel="chrome",headless=True)
 t=b.new_page(viewport={"width":1280,"height":1070})
 t.on('pageerror',lambda e:issues.append(str(e)))
 for page in ['Motion.html','Research/Study.html']:
  t.goto(Path(page).resolve().as_uri())
  t.wait_for_function('document.querySelector("video").readyState >= 1')
  for link in t.eval_on_selector_all('a[href],video[src]','links => links.map(a => a.src || a.href)'):
   url=urlsplit(link)
   if url.scheme=='file':assert Path(unquote(url.path)).exists(),link
 t.screenshot(path='Research/Preview.png')
 assert t.locator('.cal details').count()==14
 t.locator('summary').first.click()
 assert t.locator('.cal details[open]').count()==1
 t.locator('video').first.evaluate('(v)=> v.play()')
 t.wait_for_function('document.querySelector("video").currentTime > .08')
 t.locator('video').first.evaluate('(v)=> v.pause()')
 t.set_viewport_size({"width":390,"height":830})
 assert t.evaluate('document.documentElement.scrollWidth')<=390
 assert t.locator('video').count()==2
 t.locator('video').last.evaluate('(v)=> v.play()')
 t.wait_for_function('document.querySelectorAll("video")[1].currentTime > .08')
 t.locator('video').last.evaluate('(v)=> v.pause()')
 assert t.locator('#proof').count()==1
 assert t.locator('table').count()>=4
 assert not issues,issues
 print('Both local pages linked. Study playback, table, chart and mobile checks passed.')
 b.close()
