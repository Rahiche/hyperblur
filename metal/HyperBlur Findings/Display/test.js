// Smoke test the report's data selector and both plotted series without a browser.
const fs=require('node:fs'), vm=require('node:vm'), assert=require('node:assert');
const html=fs.readFileSync('../Display.html','utf8');
const els={};
const ctx={document:{getElementById(id){return els[id]??={options:[],add(v){this.options.push(v)},replaceChildren(...vs){this.options=vs}}}},Option:function(label,value){this.label=label;this.value=value}};
vm.runInNewContext(html.split('<script>')[1].split('</script>')[0],ctx);
let combos=0;
for (const opt of els.device.options){
  els.device.value=opt.value;els.device.onchange();
  for (const level of els.load.options){
    els.load.value=level.value;els.load.onchange();
    assert.equal(els.stats.innerHTML.match(/<svg /g).length,2);
    assert(!/NaN|undefined|Infinity/.test(els.stats.innerHTML));
    assert(els.stats.innerHTML.includes("HyperBlur") && els.stats.innerHTML.includes("Apple MPS"));
    for (const flag of ['','.csv','-summary.csv'].slice(1))assert(fs.existsSync(opt.value+flag));
    combos++;
  }
}
console.log('Verified both filters for',combos,'run and load combinations.');
