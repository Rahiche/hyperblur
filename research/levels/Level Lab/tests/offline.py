from playwright.sync_api import sync_playwright
from pathlib import Path
errors=[]
with sync_playwright() as p:
 browser=p.chromium.launch(channel='chrome',headless=True)
 page=browser.new_page(viewport={'width':1360,'height':970})
 page.on("pageerror",lambda e:errors.append(str(e)))
 page.goto(Path('iPhone results.html').resolve().as_uri())
 page.wait_for_function('document.getElementById("left").naturalWidth===3840')
 page.screenshot(path='desktop.png')
 for opt in page.locator('#preset option').all():
  page.select_option('#preset',opt.get_attribute('value'))
  for run in ['0','1','2']:
   page.select_option('#trial',run)
   assert not any(bad in page.locator('main').inner_text() for bad in ['undefined','NaN','Infinity'])
 for name in ['reverse','forward']:
  page.select_option('#image',name)
  page.click('#heat')
  page.wait_for_function('cached===document.getElementById("image").value')
  assert page.locator('#diff').is_visible()
  assert page.evaluate('''()=>{let ctx=document.getElementById('diff').getContext('2d');let d=ctx.getImageData(0,0,3840,360).data;return d.some((n,i)=>i%4!=3&&n>0)}''')
  page.click('#wipe')
  page.locator('#still').press('ArrowLeft')
  assert page.locator('#still').get_attribute('aria-valuenow')=='45'
 page.select_option('#preset','3840-8-32')
 page.set_viewport_size({'width':393,'height':852})
 page.screenshot(path='mobile.png')
 assert page.evaluate('document.documentElement.scrollWidth')<=393
 assert not errors,errors
 browser.close()
print('Local HTML passed on desktop and mobile viewport')
