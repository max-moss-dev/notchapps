// Memory & CPU in the island: system load, the apps using the most, and CPU in the closed island while kept there.
(function () {
  'use strict';
  const notch = window.notch;
  const island = notch?.island;
  const $ = id => document.getElementById(id);
  const ROWS = 5;
  const XMARK = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"><path d="M4.5 4.5l7 7M11.5 4.5l-7 7"/></svg>';

  const state = { sort: 'cpu', apps: [], cpu: null, mem: null, cores: navigator.hardwareConcurrency || 8, error: '', tracked: false };
  const icons = new Map();
  let confirming = null;

  const gb = bytes => (bytes / 1073741824).toFixed(bytes >= 10737418240 ? 0 : 1);
  const level = percent => percent >= 85 ? 'hot' : percent >= 60 ? 'warm' : '';
  const safely = promise => Promise.resolve(promise).catch(console.error);

  function memoryText(mb) {
    if (mb == null) return '–';
    return mb >= 1024 ? (mb / 1024).toFixed(1) + ' GB' : Math.round(mb) + ' MB';
  }

  // MARK: Data

  let busy = false;
  async function refresh() {
    if (busy || !notch) return;
    busy = true;
    try {
      const [apps, cpu, mem] = await Promise.allSettled([notch.getActiveApps({ refresh: true }), notch.getCPUUsage(), notch.getMemoryUsage()]);
      if (apps.status === 'fulfilled' && Array.isArray(apps.value?.apps)) state.apps = apps.value.apps;
      if (cpu.status === 'fulfilled' && cpu.value?.ready !== false) { state.cpu = cpu.value.usedPercent; state.cores = cpu.value.cores || state.cores; }
      if (mem.status === 'fulfilled' && mem.value?.totalBytes) state.mem = mem.value;
      state.error = apps.status === 'rejected' ? (apps.reason?.message || String(apps.reason)) : '';
    } finally {
      busy = false;
    }
    render();
    publish();
  }

  function iconFor(app) {
    const key = app.bundleIdentifier || 'pid:' + app.pid;
    if (!icons.has(key)) {
      icons.set(key, null);
      safely(notch.getAppIcon({ pid: app.pid, bundleIdentifier: app.bundleIdentifier, size: 64 }).then(r => {
        if (r?.dataURL) { icons.set(key, r.dataURL); render(); }
      }));
    }
    return icons.get(key);
  }

  // MARK: Page

  function renderMeters() {
    const cpu = state.cpu;
    $('cpuValue').innerHTML = cpu == null ? '–' : Math.round(cpu) + '<small>%</small>';
    $('cpuCores').textContent = state.cores + ' cores';
    $('cpuBar').style.width = (cpu || 0) + '%';
    $('cpuBar').className = level(cpu || 0);
    const mem = state.mem;
    if (mem) {
      const percent = mem.usedBytes / mem.totalBytes * 100;
      $('memValue').innerHTML = gb(mem.usedBytes) + '<small>GB used</small>';
      $('memTotal').textContent = 'of ' + gb(mem.totalBytes) + ' GB';
      $('memBar').style.width = percent + '%';
      $('memBar').className = level(percent);
    }
  }

  function sorted() {
    const key = state.sort === 'cpu' ? 'cpuPercent' : 'memoryMB';
    return state.apps.filter(app => app[key] != null).sort((a, b) => (b[key] || 0) - (a[key] || 0)).slice(0, ROWS);
  }

  function renderApps() {
    const list = $('apps');
    const rows = sorted();
    const key = state.sort === 'cpu' ? 'cpuPercent' : 'memoryMB';
    const top = Math.max(1, ...rows.map(app => app[key] || 0));
    list.innerHTML = '';
    for (const app of rows) {
      const li = document.createElement('li');
      li.className = 'app';
      li.title = 'Bring ' + app.name + ' forward';
      const icon = iconFor(app);
      const share = (app[key] || 0) / top * 100;
      const value = state.sort === 'cpu' ? (app.cpuPercent || 0).toFixed(app.cpuPercent >= 10 ? 0 : 1) + '%' : memoryText(app.memoryMB);
      const helpers = app.helperProcessCount > 0 ? '<small>+' + app.helperProcessCount + '</small>' : '';
      li.innerHTML = (icon ? '<img alt="" src="' + icon + '">' : '<span class="blank"></span>') +
        '<span class="name"></span><span class="value num"><span class="v">' + value + '</span><span class="track"><i style="width:' +
        Math.max(4, Math.min(100, share)) + '%"></i></span></span><button class="quit"></button>';
      li.querySelector('.name').textContent = app.name;
      if (helpers) li.querySelector('.name').insertAdjacentHTML('beforeend', helpers);
      const quit = li.querySelector('.quit');
      quit.title = 'Quit ' + app.name;
      if (app.isHost) quit.classList.add('host');
      if (confirming === app.pid) { quit.classList.add('confirm'); quit.textContent = 'Quit'; } else { quit.innerHTML = XMARK; }
      quit.addEventListener('click', event => { event.stopPropagation(); quitApp(app); });
      li.addEventListener('click', () => safely(notch.performActiveAppAction({ pid: app.pid, action: 'activate' })));
      list.appendChild(li);
    }
    $('error').hidden = !state.error;
    $('error').textContent = state.error;
  }

  let confirmTimer = null;
  function quitApp(app) {
    clearTimeout(confirmTimer);
    if (confirming !== app.pid) {
      confirming = app.pid;
      confirmTimer = setTimeout(() => { confirming = null; renderApps(); }, 3000);
      renderApps();
      return;
    }
    confirming = null;
    safely(notch.performActiveAppAction({ pid: app.pid, action: 'quit' }).then(refresh));
    renderApps();
  }

  function render() { renderMeters(); renderApps(); }

  $('sort').addEventListener('click', event => {
    const sort = event.target.closest('button')?.dataset.sort;
    if (!sort || sort === state.sort) return;
    state.sort = sort;
    for (const button of $('sort').querySelectorAll('button')) button.setAttribute('aria-pressed', String(button.dataset.sort === sort));
    renderApps();
  });

  // MARK: Closed island: CPU while the app is kept in the island

  let last = '';
  function publish() {
    if (!island) return;
    if (!state.tracked || state.cpu == null) {
      if (last) { last = ''; safely(island.end()); }
      return;
    }
    const memPercent = state.mem ? Math.round(state.mem.usedBytes / state.mem.totalBytes * 100) : null;
    const status = {
      title: 'CPU ' + Math.round(state.cpu) + '%' + (memPercent == null ? '' : ' · Memory ' + memPercent + '%'),
      icon: 'gauge.with.dots.needle.50percent',
      level: 'ambient',
      trailing: Math.round(state.cpu) + '%',
      tint: state.cpu >= 85 ? '#FF6B5E' : state.cpu >= 60 ? '#F5C451' : '#5FD38D'
    };
    const json = JSON.stringify(status);
    if (json !== last) { last = json; safely(island.update(status)); }
  }

  if (island) {
    safely(island.tracked().then(tracked => { state.tracked = tracked; publish(); }));
    island.on('track', ({ tracked }) => { state.tracked = !!tracked; publish(); });
  }

  // MARK: Size

  let lastHeight = 0;
  function resize() {
    const height = Math.max(60, Math.min(480, Math.ceil($('app').getBoundingClientRect().height)));
    if (height !== lastHeight && island) { lastHeight = height; safely(island.resize(height)); }
  }
  new ResizeObserver(resize).observe($('app'));

  const interval = setInterval(refresh, 2500);
  refresh();
  resize();
  window.addEventListener('pagehide', () => { clearInterval(interval); if (island) safely(island.end()); });
})();
