// Artifacts in the island: the list of Claude artifacts that Claude Code sessions published. NotchApps writes
// artifacts.json (the Artifact tool's PostToolUse hook, see ArtifactLog.swift); this page only reads it and opens links.
(function () {
  'use strict';
  const notch = window.notch;
  const island = notch?.island;
  const $ = id => document.getElementById(id);
  const safely = promise => Promise.resolve(promise).catch(console.error);
  const POLL_MS = 3000;
  const FRESH_MS = 60 * 1000;

  let items = [];
  let lastText = null;
  let lastHeight = 0;

  function ago(at) {
    const s = Math.max(0, Math.round((Date.now() - at) / 1000));
    if (s < 60) return 'now';
    if (s < 3600) return Math.floor(s / 60) + ' min';
    if (s < 86400) return Math.floor(s / 3600) + ' h';
    return Math.floor(s / 86400) + ' d';
  }

  function host(url) {
    return /^https:\/\/claude\.ai\/(?:code\/)?artifact\/[A-Za-z0-9_-]+$/.test(url) ? url : null;
  }

  function render() {
    const list = $('list');
    const scrolled = list.scrollTop;
    list.textContent = '';
    for (const item of items) {
      const url = host(item.url);
      if (!url) continue;
      const li = document.createElement('li');
      const button = document.createElement('button');
      button.className = 'item' + (Date.now() - item.at < FRESH_MS ? ' fresh' : '');
      button.title = 'Open in your browser';
      const title = document.createElement('span');
      title.className = 'title';
      title.textContent = item.title || 'Artifact';
      const sub = document.createElement('span');
      sub.className = 'sub caption';
      sub.textContent = item.project || 'Claude Code';
      const when = document.createElement('span');
      when.className = 'when num';
      when.textContent = ago(item.at);
      button.append(title, sub, when);
      button.addEventListener('click', () => safely(notch?.openURL(url)));
      li.appendChild(button);
      list.appendChild(li);
    }
    const shown = list.children.length;
    $('count').textContent = shown ? String(shown) : '';
    $('empty').hidden = shown > 0;
    list.hidden = shown === 0;
    list.scrollTop = scrolled;
    resize();
  }

  async function load() {
    let text = null;
    try { text = await notch?.readDataFile('artifacts.json'); } catch (e) { console.error(e); }
    if (text === lastText) { return; }
    lastText = text;
    try {
      const parsed = text ? JSON.parse(text) : {};
      items = Array.isArray(parsed.artifacts) ? parsed.artifacts.filter(a => a && typeof a.url === 'string' && typeof a.at === 'number') : [];
    } catch (e) {
      console.error(e);
      items = [];
    }
    render();
  }

  function resize() {
    const big = document.documentElement.classList.contains('big');
    const height = Math.max(60, Math.min(big ? 660 : 480, Math.ceil($('app').getBoundingClientRect().height)));
    if (height !== lastHeight && island) { lastHeight = height; safely(island.resize(height)); }
  }

  const setBig = big => { document.documentElement.classList.toggle('big', !!big); lastHeight = 0; setTimeout(resize, 0); };
  if (island) {
    safely(island.view().then(v => setBig(v.big)));
    island.on('view', v => setBig(v.big));
    island.on('open', () => { lastText = null; load(); });
  }
  new ResizeObserver(resize).observe($('app'));

  load();
  setInterval(load, POLL_MS);
  // The relative times ("2 min") move on without new data.
  setInterval(render, 30 * 1000);
})();
