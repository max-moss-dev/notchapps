// Tasks in the island: the running task on top, the list, and the running task counting up in the closed island.
(function () {
  'use strict';
  const T = window.Tasks;
  const notch = window.notch;
  const island = notch?.island;
  const $ = id => document.getElementById(id);
  const safely = promise => Promise.resolve(promise).catch(console.error);

  const ICONS = {
    play: '<svg viewBox="0 0 16 16" fill="currentColor"><path d="M4.5 2.8v10.4c0 .6.6.9 1.1.6l8.2-5.2a.7.7 0 0 0 0-1.2L5.6 2.2c-.5-.3-1.1 0-1.1.6Z"/></svg>',
    pause: '<svg viewBox="0 0 16 16" fill="currentColor"><rect x="3.5" y="2.5" width="3.2" height="11" rx="1"/><rect x="9.3" y="2.5" width="3.2" height="11" rx="1"/></svg>',
    check: '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M3.5 8.5l3 3 6-7"/></svg>',
    stop: '<svg viewBox="0 0 16 16" fill="currentColor"><rect x="3.5" y="3.5" width="9" height="9" rx="2"/></svg>',
    xmark: '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"><path d="M4.5 4.5l7 7M11.5 4.5l-7 7"/></svg>'
  };

  $('pause').innerHTML = ICONS.pause;
  $('finish').innerHTML = ICONS.check;

  let showDone = false;
  let editing = null;

  // MARK: Page

  function renderCurrent() {
    const task = T.running();
    $('current').hidden = !task;
    if (!task) return;
    $('currentTitle').textContent = task.title;
    $('currentTime').textContent = T.clock(T.elapsed(task));
  }

  function row(task) {
    const li = document.createElement('li');
    li.className = 'task' + (task.done ? ' done' : '');
    li.dataset.id = task.id;
    li.innerHTML = '<button class="check" title="' + (task.done ? 'Not done' : 'Done') + '">' + ICONS.check + '</button>' +
      '<span class="title"></span><span class="meta"><span class="spent num"></span>' +
      (task.done ? '' : '<button class="play" title="Start the timer">' + ICONS.play + '</button>') +
      '<button class="delete" title="Delete">' + ICONS.xmark + '</button></span>';
    li.querySelector('.title').textContent = task.title;
    li.querySelector('.spent').textContent = T.total(T.elapsed(task));
    li.querySelector('.check').addEventListener('click', () => T.toggleDone(task.id));
    li.querySelector('.play')?.addEventListener('click', () => T.start(task.id));
    li.querySelector('.delete').addEventListener('click', () => T.remove(task.id));
    li.querySelector('.title').addEventListener('dblclick', () => edit(li, task));
    return li;
  }

  /// A text box that grows with what is typed (up to a few lines), Return saves, Shift+Return starts a new line.
  function grow(box) {
    box.style.height = 'auto';
    box.style.height = Math.min(box.scrollHeight, 132) + 'px';
  }

  function edit(li, task) {
    editing = task.id;
    const title = li.querySelector('.title');
    const input = document.createElement('textarea');
    input.className = 'title-input';
    input.value = task.title;
    input.maxLength = 1000;
    input.rows = 1;
    title.replaceWith(input);
    grow(input);
    input.focus();
    input.setSelectionRange(input.value.length, input.value.length);
    let finished = false;
    const finish = save => {
      if (finished) return;
      finished = true;
      editing = null;
      if (save) T.rename(task.id, input.value); else render();
    };
    input.addEventListener('input', () => { grow(input); resize(); });
    input.addEventListener('keydown', event => {
      if (event.key === 'Enter' && !event.shiftKey) { event.preventDefault(); finish(true); }
      if (event.key === 'Escape') finish(false);
    });
    input.addEventListener('blur', () => finish(true));
  }

  function render() {
    if (editing) return;
    renderCurrent();
    const running = T.running();
    const open = T.open().filter(t => t !== running);
    const done = T.done();
    const list = $('tasks');
    list.innerHTML = '';
    if (prod && prod.title && !prod.running) list.appendChild(prodRow());
    open.forEach(task => list.appendChild(row(task)));
    if (showDone) done.forEach(task => list.appendChild(row(task)));
    $('empty').hidden = open.length > 0 || !!running || !!(prod && prod.title) || (showDone && done.length > 0);
    $('footer').hidden = done.length === 0;
    $('toggleDone').textContent = (showDone ? 'Hide ' : 'Show ') + done.length + ' done';
  }

  const add = () => {
    if (T.add($('addInput').value)) { $('addInput').value = ''; grow($('addInput')); }
  };
  $('addForm').addEventListener('submit', event => { event.preventDefault(); add(); });
  $('addInput').addEventListener('input', () => { grow($('addInput')); resize(); });
  $('addInput').addEventListener('keydown', event => {
    if (event.key === 'Enter' && !event.shiftKey) { event.preventDefault(); add(); }
    if (event.key === 'Escape') { $('addInput').value = ''; grow($('addInput')); $('addInput').blur(); }
  });
  $('pause').addEventListener('click', () => T.pause());
  $('finish').addEventListener('click', () => { const t = T.running(); if (t) T.toggleDone(t.id); });
  $('toggleDone').addEventListener('click', () => { showDone = !showDone; render(); });
  $('clearDone').addEventListener('click', () => { T.clearDone(); showDone = false; render(); });

  // MARK: Productive timer (from the browser extension, through the app)

  let prod = null;
  let prodAt = 0;
  const STEP = 15;
  const minutesText = (m) => { m = Math.round(m); return m >= 60 ? Math.floor(m / 60) + 'h' + (m % 60 ? ' ' + (m % 60) + 'm' : '') : m + 'm'; };

  function renderProd() {
    const box = $('prod');
    // Running: the card on top. Stopped: it moves down into the list (see prodRow), marked as Productive's.
    box.hidden = !prod || !prod.title || !prod.running;
    if (box.hidden) return;
    const elapsed = prod.running ? (Date.now() - prodAt) / 1000 : 0;
    const used = (prod.usedSeconds || 0) + elapsed;
    const limit = prod.limitMinutes || 0;
    const left = limit ? limit * 60 - used : null;
    $('prodTitle').textContent = prod.title;
    $('prodCaption').textContent = 'Productive' + (prod.number ? ' ' + prod.number : '') + (prod.running ? '' : ' · stopped');
    const icon = $('prodIcon');
    if (prod.iconURL && icon.dataset.src !== prod.iconURL) { icon.dataset.src = prod.iconURL; icon.src = prod.iconURL; }
    icon.hidden = !prod.iconURL;
    $('prodTime').textContent = left != null && left > 0 ? T.clock(left * 1000) : T.clock((left != null ? -left : used) * 1000);
    box.classList.toggle('over', left != null && left <= 0 && prod.running);
    box.classList.toggle('warn', left != null && left > 0 && left <= 5 * 60 && prod.running);
    $('prodToggle').innerHTML = prod.running ? ICONS.stop : ICONS.play;
    $('prodToggle').title = prod.running ? 'Stop the timer' : 'Resume';
    const canLimit = !!prod.taskId;
    $('prodLimit').hidden = false;
    $('limitMinus').disabled = !canLimit || !limit;
    $('limitPlus').disabled = !canLimit;
    $('limitClear').hidden = !prod.ownLimit;
    $('prodLimitText').textContent = !canLimit ? 'No task: no limit' : limit
      ? (left > 0 ? 'Left ' : 'Over by ') + T.clock(Math.abs(left) * 1000) + ' · limit ' + minutesText(limit) + (prod.ownLimit ? '' : ' (estimate)')
      : 'No limit · add one';
    $('prodBar').hidden = !limit;
    $('prodBarFill').style.width = limit ? Math.min(100, Math.max(0, used / (limit * 60) * 100)) + '%' : '0';
  }

  // The stopped Productive timer, as a row of the list with Productive's icon and name.
  function prodRow() {
    const li = document.createElement('li');
    li.className = 'task from-productive';
    const icon = document.createElement('img');
    icon.className = 'row-icon';
    icon.alt = '';
    // Always takes its column, so the title never slides into it when there is no icon.
    if (prod.iconURL) icon.src = prod.iconURL; else icon.style.visibility = 'hidden';
    const text = document.createElement('span');
    text.className = 'title';
    text.textContent = prod.title;
    const sub = document.createElement('span');
    sub.className = 'sub';
    const tag = document.createElement('span');
    tag.className = 'tag';
    tag.textContent = 'Productive' + (prod.number ? ' ' + prod.number : '');
    const spent = document.createElement('span');
    spent.className = 'num';
    spent.textContent = 'stopped · ' + T.total((prod.usedSeconds || 0) * 1000);
    sub.append(tag, spent);
    text.appendChild(sub);
    const meta = document.createElement('span');
    meta.className = 'meta';
    const play = document.createElement('button');
    play.className = 'play';
    play.title = 'Resume in Productive';
    play.innerHTML = ICONS.play;
    play.addEventListener('click', () => safely(notch.productive.command('resume')));
    meta.append(play);
    li.append(icon, text, meta);
    // Clicking the row goes to Productive (its tab in the browser); the play button resumes the timer.
    li.style.cursor = 'pointer';
    li.title = 'Open in Productive';
    li.addEventListener('click', event => { if (!event.target.closest('button')) safely(notch.productive.command('open')); });
    return li;
  }

  function takeProd(snapshot) {
    prod = snapshot && !snapshot.none ? snapshot : null;
    prodAt = Date.now();
    renderProd();
    render();
  }

  function setLimit(minutes) {
    if (!prod || !prod.taskId) return;
    prod.limitMinutes = minutes || prod.estimateMinutes || 0;
    prod.ownLimit = !!minutes;
    renderProd();
    safely(notch.productive.setLimit(prod.taskId, minutes || 0).then(() => notch.productive.get()).then(takeProd));
  }
  const baseLimit = () => prod.limitMinutes || Math.ceil((((prod.usedSeconds || 0) / 60) || 0) / STEP) * STEP;
  $('limitMinus').innerHTML = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M3.5 8h9"/></svg>';
  $('limitPlus').innerHTML = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M3.5 8h9M8 3.5v9"/></svg>';
  $('limitPlus').addEventListener('click', () => setLimit(baseLimit() + STEP));
  $('limitMinus').addEventListener('click', () => setLimit(Math.max(STEP, baseLimit() - STEP)));
  $('limitClear').addEventListener('click', () => setLimit(0));
  $('prod').querySelector('.prod-main').addEventListener('click', event => { if (!event.target.closest('button')) safely(notch.productive.command('open')); });
  $('prod').querySelector('.prod-main').style.cursor = 'pointer';
  $('prodToggle').addEventListener('click', () => { if (prod) safely(notch.productive.command(prod.running ? 'stop' : 'resume')); });
  if (notch?.productive) {
    notch.surfaces.on((event) => { if (event.type === 'productive') takeProd(event.data); });
    safely(notch.productive.get().then(takeProd));
  }

  // MARK: Closed island: the running task counts up (the host draws the time from startedAt)

  let last = '';
  function publish() {
    if (!island) return;
    const task = T.running();
    if (!task) {
      if (last) { last = ''; safely(island.end()); }
      return;
    }
    const status = {
      title: task.title.replace(/\s+/g, ' '),
      icon: 'checklist',
      startedAt: task.startedAt - task.spent,
      tint: '#ED795B',
      actions: [
        { id: 'pause', title: 'Pause', icon: 'pause.fill' },
        { id: 'done', title: 'Done', icon: 'checkmark' }
      ]
    };
    const json = JSON.stringify(status);
    if (json !== last) { last = json; safely(island.update(status)); }
  }

  if (island) {
    island.on('action', event => {
      const task = T.running();
      if (!task) return;
      if (event.id === 'pause') T.pause(task.id);
      if (event.id === 'done') T.toggleDone(task.id);
    });
  }

  // MARK: Size

  let lastHeight = 0;
  function resize() {
    const height = Math.max(60, Math.min(480, Math.ceil($('app').getBoundingClientRect().height)));
    if (height !== lastHeight && island) { lastHeight = height; safely(island.resize(height)); }
  }
  new ResizeObserver(resize).observe($('app'));

  T.on(() => { render(); publish(); });
  const interval = setInterval(() => { renderCurrent(); renderProd(); }, 1000);
  T.load();
  render();
  resize();
  window.addEventListener('pagehide', () => { clearInterval(interval); if (island) safely(island.end()); });
})();
