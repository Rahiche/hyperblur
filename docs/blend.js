(() => {
  const select = name => document.getElementById('blend-' + name);
  const methods = {
    gpuProject5: 'Five moments',
    gpuCopy5: 'With copy',
    gpuCenter5: 'Center',
    gpuQuad5: 'Sixteen regions',
    gpuDirect5: 'Direct sparse',
    gpuBox5: 'Fresh dense',
    gpuEngine5: 'Flutter grid',
    gpuClear: 'Clear'
  };
  function update() {
    const device = select('device').value;
    const data = window.hbBlend[device];
    const metric = Number(select('metric').value);
    const fmt = n => n.toFixed(metric === 0 ? 1 : 2);
    const rows = Object.entries(methods).map(([key, name]) => {
      const values = data.methods[key].map(r => r[metric]);
      const sorted = [...values].sort((x, y) => x - y);
      return {key, name, values, mid: sorted[Math.floor(sorted.length / 2)],
        low: sorted[0], high: sorted[sorted.length - 1]};
    });
    const count = rows[0].values.length;
    const max = metric === 0 ? data.hz : metric === 5 ? 100 : Math.ceil(Math.max(...rows.map(r => r.high)));
    const percent = x => Math.min(100, x / max * 100) + '%';
    select('meta').textContent = data.width + ' × ' + data.height + '  ·  ' + data.hz +
      ' Hz  ·  ' + count + ' rounds of ' + data.samples + ' frames';
    const bars = select('bars');
    const table = select('trials');
    bars.replaceChildren();
    table.replaceChildren();
    const head = table.createTHead().insertRow();
    ['Method', ...rows[0].values.map((_, i) => i + 1)].forEach(label => {
      const th = document.createElement('th');
      th.textContent = label;
      head.append(th);
    });
    const body = table.createTBody();
    rows.forEach(({key, name, values, mid, low, high}) => {
      const bar = document.createElement('div');
      bar.setAttribute('role', 'listitem');
      bar.className = 'blend-row' + (key === 'gpuProject5' ? ' selected' : '');
      bar.innerHTML = '<span></span><div><i></i><b></b></div><strong></strong>';
      bar.firstChild.textContent = name;
      bar.lastChild.textContent = fmt(mid);
      bar.querySelector('i').style.width = percent(mid);
      const range = bar.querySelector('b');
      range.style.left = percent(low);
      range.style.width = percent(high - low);
      bar.title = name + '  ·  ' + fmt(low) + ' – ' + fmt(high);
      bars.append(bar);
      const tr = body.insertRow();
      if (key === 'gpuProject5') tr.classList.add('focus');
      [name, ...values.map(fmt)].forEach(label => { tr.insertCell().textContent = label; });
    });
    select('scale').textContent = (metric === 0 ? 'Higher is better' : 'Lower is better') +
      '  ·  Scale 0 – ' + max + (metric === 0 ? ' fps' : metric === 5 ? '%' : ' ms') +
      '  ·  White marks show the range';
  }
  ['device', 'metric'].forEach(n => select(n).addEventListener('change', update));
  update();
})();
