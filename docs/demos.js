(() => {
  'use strict';
  const {clips, fps: defaultFps, seconds} = window.hyperBlurVideos;
  const folder = 'demos/comparisons/';
  const repoFolder = 'https://raw.githubusercontent.com/Rahiche/hyperblur/main/benchmarks/results/focus/video/';
  const $ = id => document.getElementById(id);
  const video = document.querySelector('video');
  let fps = defaultFps;
  let totalFrames = seconds * fps;
  const key = 'hyperblur-reviewed-v1';
  const query = new URLSearchParams(location.search);
  let resolution = query.get('quality') === '4k' ? '4k' : '1080p';
  let active = clips.find(c => c.id === query.get('clip')) ||
    clips.find(c => c.id === 'live-depth') || clips[0];
  let category = 'All';
  let reviewed = new Set();
  let pendingTime = 0;
  let resume = false;
  try {
    reviewed = new Set(JSON.parse(localStorage.getItem(key) || '[]'));
  } catch {
    $('saved').textContent = 'Review marks last for this visit.';
  }
  const buttons = new Map();
  const items = new Map();
  const tags = [...new Set(clips.map(c => c.category))];
  const categories = ['All', 'Live macOS', ...tags.filter(t => t !== 'Live macOS')];
  $('summary').textContent = clips.length + ' scenes · 4K and 1080p · ' + seconds + ' seconds each';
  function visible() {
    return clips.filter(c => category === 'All' || c.category === category);
  }
  function showList(center) {
    for (const [tag, button] of buttons) button.setAttribute('aria-pressed', tag === category);
    for (const clip of clips) {
      const button = items.get(clip);
      const seen = reviewed.has(clip.id);
      button.hidden = category !== 'All' && category !== clip.category;
      button.setAttribute('aria-current', clip === active);
      button.querySelector('.done').hidden = !seen;
      button.setAttribute('aria-label', clip.title + (seen ? ', reviewed' : ''));
    }
    $('progress').textContent = clips.filter(c => reviewed.has(c.id)).length + ' of ' + clips.length + ' reviewed';
    $('review').setAttribute('aria-pressed', reviewed.has(active.id));
    $('review').textContent = reviewed.has(active.id) ? '✓ Reviewed' : 'Mark reviewed';
    if (center) {
      const item = items.get(active);
      const list = $('list');
      const pos = item.getBoundingClientRect().top - list.getBoundingClientRect().top;
      if (pos < 0 || pos + item.offsetHeight > list.clientHeight) {
        list.scrollTop += pos - (list.clientHeight - item.offsetHeight) / 2;
      }
    }
  }
  function frameNumber() {
    const t = video.readyState ? video.currentTime : pendingTime;
    return Math.min(totalFrames-1, Math.max(0, Math.floor(t * fps + 0.00001)));
  }
  function frameReadout() {
    $('frame').textContent = String(frameNumber()+1).padStart(3,'0') + ' / ' + totalFrames;
  }
  function selectClip(clip, quality, keep = false) {
    resume = keep && (video.readyState ? !video.paused : resume);
    pendingTime = keep ? (video.readyState ? video.currentTime : pendingTime) : 0;
    active = clip;
    fps = clip.fps || defaultFps;
    totalFrames = seconds * fps;
    resolution = quality;
    video.pause();
    $('error').hidden = true;
    const path = (clip.repositoryVideo ? repoFolder : folder) + clip.id + '-' + resolution + '.mp4';
    $('hd').setAttribute('aria-pressed', resolution === '1080p');
    $('uhd').setAttribute('aria-pressed', resolution === '4k');
    $('title').textContent = clip.title;
    $('meta').textContent = [String(clip.number).padStart(2,'0'), clip.renderer, clip.source].join('   /   ');
    $('description').textContent = clip.description;
    $('study').href = clip.id.startsWith('feed-') ? 'benchmarks.html#stream' : clip.id.startsWith('blend-') ? 'benchmarks.html#blend' : clip.id.startsWith('skyline-') ? 'benchmarks.html#transport' : clip.id.startsWith('city-') ? 'benchmarks.html#updates' : ['shuffled-glass', 'minimax-glass'].includes(clip.id) ? 'benchmarks.html#sparse' : clip.repositoryVideo ? 'benchmarks.html#continuous' : 'benchmarks.html#focus';
    $('study').hidden = !clip.repositoryVideo;
    $('timing').hidden = !clip.timing;
    if (clip.timing) {
      $('compare').href = 'benchmarks.html#' + (clip.id === 'live-depth' ? 'focus' : 'particles');
      const t = clip.timing[quality];
      $('raster').textContent = (t.rasterUs / 1000).toFixed(2) + ' ms';
      $('build').textContent = (t.uiUs / 1000).toFixed(2) + ' ms';
      $('cadence').textContent = t.cadence.toFixed(1) + ' fps';
    }
    $('capture').hidden = !clip.captured;
    if (clip.captured) {
      $('capture').textContent = clip.captured[quality] + ' source frames used in ' + seconds +
        ' seconds at ' + (quality === '4k' ? '4K' : '1080p') +
        '. The video holds frames to keep real time. Recording adds overhead.';
    }
    $('warning').hidden = clip.category !== 'Stress tests';
    $('download').href = path;
    $('download').textContent = 'Download ' + (quality === '4k' ? '4K' : '1080p') + ' · ' +
        (clip.bytes[quality] / 1000000).toFixed(1) + ' MB';
    document.title = clip.title + ' · HyperBlur demos';
    video.setAttribute('aria-label', clip.title + ' at ' + resolution);
    video.poster = folder + clip.id + '.jpg';
    video.src = path;
    video.defaultPlaybackRate = Number($('rate').value);
    video.load();
    const url = new URL(location.href);
    url.searchParams.set('clip', clip.id);
    url.searchParams.set('quality', quality);
    history.replaceState(null, '', url);
    frameReadout();
    showList(true);
  }
  function step(delta) {
    resume = false;
    video.pause();
    const frame = Math.min(totalFrames-1, Math.max(0, frameNumber() + delta));
    pendingTime = (frame + 0.5) / fps;
    if (video.readyState) video.currentTime = pendingTime;
    else if (video.preload === 'none') video.load();
    frameReadout();
  }
  video.addEventListener('loadedmetadata', () => {
    if (pendingTime) video.currentTime = Math.min(pendingTime, video.duration-0.5/fps);
    video.playbackRate = Number($('rate').value);
    if (resume) video.play().catch(() => {});
    resume = false;
    frameReadout();
  });
  video.addEventListener('error', () => { $('error').hidden = false; });
  for (const event of ['timeupdate','seeked','pause','ended']) video.addEventListener(event, frameReadout);
  $('rate').onchange = () => { video.playbackRate = Number($('rate').value); };
  $('loop').onchange = () => { video.loop = $('loop').checked; };
  $('back').onclick = () => step(-1);
  $('forward').onclick = () => step(1);
  $('hd').onclick = () => { if (resolution !== '1080p') selectClip(active, '1080p', true); };
  $('uhd').onclick = () => { if (resolution !== '4k') selectClip(active, '4k', true); };
  $('next').onclick = () => {
    const pool = visible();
    selectClip(pool[(pool.indexOf(active)+1) % pool.length], resolution);
  };
  $('review').onclick = () => {
    if (reviewed.has(active.id)) reviewed.delete(active.id);
    else reviewed.add(active.id);
    try {
      localStorage.setItem(key, JSON.stringify([...reviewed]));
    } catch {
      $('saved').textContent = 'Review marks last for this visit.';
    }
    showList(false);
  };
  for (const tag of categories) {
    const button = document.createElement('button');
    button.textContent = tag;
    button.onclick = () => {
      category = tag;
      $('list').scrollTop = 0;
      if (!visible().includes(active)) selectClip(visible()[0], resolution);
      else showList(true);
    };
    document.querySelector('.filters').append(button);
    buttons.set(tag, button);
  }
  for (const c of clips) {
    const button = document.createElement('button');
    button.className = 'item';
    const poster = document.createElement('img');
    poster.alt = '';
    poster.loading = 'lazy';
    poster.src = folder + c.id + '.jpg';
    const info = document.createElement('span');
    const caption = document.createElement('small');
    caption.textContent = String(c.number).padStart(2,'0') + '  /  ' + c.renderer.toUpperCase();
    info.append(caption, c.title);
    const done = document.createElement('span');
    done.className = 'done';
    done.textContent = '✓';
    button.append(poster, info, done);
    button.onclick = () => {
      selectClip(c, resolution);
      if (window.innerWidth <= 930) document.querySelector('.screen').scrollIntoView({block:'start'});
    };
    items.set(c, button);
    $('list').append(button);
  }
  selectClip(active, resolution);
})();
