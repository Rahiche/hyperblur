from pathlib import Path
from playwright.sync_api import sync_playwright
import sys
root=Path(sys.argv[1]).resolve()
with sync_playwright() as p:
 b=p.chromium.launch(channel='chrome',headless=True)
 q=b.new_page(viewport={'width':1220,'height':1000})
 errors=[]
 q.on("pageerror",lambda e:errors.append(str(e)))
 for f in ['Witnesses.html','Review.html']:
  if not (root/f).exists():continue
  q.goto((root/f).as_uri())
  q.screenshot(path=str(root/(f[:-5]+'.png')))
  if f.startswith('Witness'):
   for j in range(6):
    q.locator('button').nth(j).click()
    assert q.locator('#target').inner_text().startswith('Patch '+str(j+1))
    print(j+1,q.locator('aside b').all_inner_texts())
  else:
   from urllib.parse import urlsplit,unquote
   for a in q.eval_on_selector_all("a","links=>links.map(x=>x.href)"):
    u=urlsplit(a)
    if u.scheme=='file':
     assert Path(unquote(u.path)).is_file(),a
     if u.fragment:assert q.locator('#'+u.fragment).count(),a
  q.set_viewport_size({'width':390,'height':844})
  assert q.evaluate('document.documentElement.scrollWidth<=390')
  q.set_viewport_size({'width':1220,'height':1000})
  assert not errors,errors
 b.close()
