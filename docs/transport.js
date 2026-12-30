(() => {
  'use strict';
  const el = id => document.getElementById(id);
  const put = (id, text) => { el(id).textContent = text; };
  const ms = values => ([...values].sort((x, y) => x - y)[1] / 1000).toFixed(3);
  const labels = {
    lines: 'Exact lines', snap: 'Nearest', linear: 'Linear', midpoint: 'Midpoint',
    dense: 'Fresh dense', minimax: 'Sparse minimax', exact: 'Fresh integer',
    pair: 'Two images', split: 'Exact fragments', cap: 'Capped fragments',
    pan5: 'Nearest', linear5: 'Linear', mid5: 'Midpoint', box5: 'Fresh dense',
    engine5: 'Flutter grid', clear: 'Blur off', minimax5: 'Sparse minimax'
  };

  function table(id, rows, focus) {
    const target = el(id);
    target.replaceChildren();
    for (const [key, ...values] of rows) {
      const row = target.insertRow();
      if (key === focus) row.className = 'focus';
      for (const v of [labels[key], ...values]) row.insertCell().textContent = v;
    }
  }

  function light() {
    const n = +el('light-mean').value, d = +el('light-step').value;
    const lo = Math.max(0, n - 8 * (8 - d)), hi = Math.min(n, 8 * d);
    const g = el('light-strip').getContext('2d');
    g.clearRect(0, 0, 1056, 290);
    g.textAlign = 'center';
    g.font = 'bold 32px system-ui';
    for (const [idx, count] of [lo, hi].entries()) {
      const left = 70 + idx * 550;
      for (let i = 0; i < 64; i++) {
        const x = i % 8, y = Math.floor(i / 8);
        const on = x < d ? y * d + x < count : y * (8 - d) + x - d < n - count;
        g.fillStyle = on ? '#eaf8ff' : '#233753';
        g.fillRect(left + x * 45, 8 + y * 28, 42, 25);
      }
      g.strokeStyle = '#fbbf62';
      g.lineWidth = 6;
      g.strokeRect(left - 4, 4, 45 * d + 5, 229);
      g.fillStyle = '#fbbf62';
      g.fillText((idx ? 'Most' : 'Least') + ' light  ·  ' + count, left + 178, 278);
    }
    put('mean-text', Math.round(100 * n / 64) + '%');
    put('step-text', d + (d === 1 ? ' pixel' : ' pixels'));
    put('light-text', 'Both cells contain ' + n + ' white pixels. The outlined strip can contain ' +
        lo + ' to ' + hi + '. Midpoint estimates ' + (lo + hi) / 2 + ' and linear estimates ' + (n * d / 8) + '.');
    const c = 255 * 4108226 / (32 * 2 ** 24);
    put('light-bound', 'At this displacement, the worst ideal blur error over all possible cell means is ' +
        (c * Math.min(d, 8 - d)).toFixed(2) + ' levels for midpoint and ' +
        (c * 2 * d * (1 - d / 8)).toFixed(2) + ' for linear, before rounding.');
  }

  function live() {
    const key = el('t-device').value;
    const m = el('t-motion').value, probe = el('t-probe').value;
    const data = window.blurPan[key], rows = data.early.timing[m];
    const hz = {mac: 60, pixel: 120, galaxy: 90}[key];
    table('t-live', ['mid5', 'linear5', 'pan5', 'box5', 'engine5', 'clear'].map(k => {
      const [fps, , med, p95] = rows[k];
      return [k, med.toFixed(2), p95.toFixed(2), fps.toFixed(1)];
    }), 'mid5');
    const share = k => Math.round(rows[k][2] * hz / 10) + '%';
    put('t-budget', 'At ' + hz + ' Hz, a frame lasts ' + (1000 / hz).toFixed(2) +
        ' ms. The median raster stage used ' + share('mid5') + ' of that time for midpoint and ' +
        share('box5') + ' for fresh dense blur. UI work and GPU scheduling can still limit the frame rate.');
    const quality = data.early.probes[probe];
    table('t-quality', ['mid5', 'linear5', 'pan5', 'minimax5'].map(k => {
      const [peak, , jump, rms] = quality[k];
      return [k, peak, jump, rms.toFixed(3)];
    }), 'mid5');
    const ctrl = data.pan.timing[7];
    put('t-control', 'In the first horizontal session, Flutter’s grid filter took ' +
        ctrl.engine5[2].toFixed(2) + ' ms fresh and ' + ctrl.enginePan5[2].toFixed(2) +
        ' ms with the nearest cache. They reached ' + ctrl.engine5[0].toFixed(1) + ' and ' +
        ctrl.enginePan5[0].toFixed(1) + ' app frames/s respectively.');
    if (data.repeat) {
      const again = data.repeat.timing[m];
      el('t-budget').textContent += ' In a separate Mac repeat, midpoint took ' +
          again.mid5[2].toFixed(3) + ' ms and fresh dense took ' + again.box5[2].toFixed(3) + ' ms.';
    }
    const old = data.smooth.timing[m];
    put('t-previous', 'The earlier midpoint shader ran at the second reduction pass. In its session, midpoint took ' +
        old.mid5[2].toFixed(2) + ' ms and fresh dense took ' + old.box5[2].toFixed(2) +
        ' ms. Compare within each session. The table uses the newer first-pass implementation.');
  }

  function native() {
    const rows = window.blurMetal[+el('t-axis').value];
    table('t-metal', Object.entries(rows).map(([key, v]) =>
      [key, ms(v.prep), ms(v.full), v.peak]), 'midpoint');
    put('t-meta', 'The mean absolute RGB error was ' + rows.midpoint.mae.toFixed(3) +
        ' for midpoint and ' + rows.linear.mae.toFixed(3) + ' for linear. Exact lines matched every checked pixel.');
  }

  function damage() {
    const row = window.blurTransport[+el('t-case').value];
    const scattered = row.case[2] === 2;
    const methods = ['exact', 'dense', 'minimax', 'pair', 'split', 'cap'];
    table('t-changes', methods.map((key, i) =>
      [key, ms(row.prepare[i]), ms(row.full[i]), row.peak[i]]), scattered ? 'cap' : 'split');
    put('t-damage', scattered ?
      'One point changes in every world tile, plus a changing card. Exact fragments need a refresh in every affected tile. The two-image control corrects isolated points directly.' :
      'Exact fragments matched the fresh integer render. The two-image control also matched it, using both full-resolution images.');
  }
  window.blurTransport.forEach(({case: [x, y, edits]}, index) => {
    const label = ['Pan only', 'Pan + card', 'Pan + card + points'][edits];
    el('t-case').add(new Option(label + ' · ' + x + ', ' + y + ' px', index));
  });
  el('t-case').value = '7';
  for (const id of ['light-mean', 'light-step']) el(id).addEventListener('input', light);
  for (const id of ['t-device', 't-motion', 't-probe']) el(id).addEventListener('change', live);
  el('t-axis').addEventListener('change', native);
  el('t-case').addEventListener('change', damage);
  light();
  live();
  native();
  damage();
})();
