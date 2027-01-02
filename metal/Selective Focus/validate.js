// Offline smoke test of table filters, overlay controls and linked frames.
const fs=require('fs'),assert=require('node:assert/strict'),vm=require('node:vm')
const html=fs.readFileSync('Results.html','utf8')
const ids={}
for(const found of html.matchAll(/ id="([^"]+)"/g)){
 ids[found[1]]={
  style:{}, options:[], rows:[], add(x){this.options.push(x)}, replaceChildren(){this.rows=[]},
  insertRow(){let r={cells:[],insertCell(){let c={style:{}};this.cells.push(c);return c}};this.rows.push(r);return r}
 }
}
const ctx={document:{getElementById:id=>ids[id]},Option:class {constructor(label,value){this.value=value}}}
vm.runInNewContext(html.split('<script>')[1].split('</script>')[0],ctx)
assert.ok(ids.rows.rows.length>=4)
for(const option of ids.case.options){
 ids.case.value=option.value
 ids.case.onchange()
 assert.ok(ids.rows.rows.length>0)
 for (const row of ids.rows.rows)assert.ok(Number(row.cells[1].textContent)>0)
}
for(const opt of ids.a.options){
 ids.a.value=opt.value;ids.a.onchange()
 assert.ok(fs.existsSync(decodeURIComponent(ids.left.src)))
}
ids.position.value=23;ids.position.oninput()
assert.equal(ids.split.style.left,"23%")
console.log(ids.case.options.length,"settings and",ids.a.options.length,"frames passed")
