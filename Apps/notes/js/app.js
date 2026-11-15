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

  function edit(li, task) {
    editing = task.id;
    const title = li.querySelector('.title');
    const input = document.createElement('input');
    input.type = 'text';
    input.className = 'title-input';
    input.value = task.title;
    input.maxLength = 200;
    title.replaceWith(input);
    input.focus();
    input.select();
    let finished = false;
    const finish = save => {
      if (finished) return;
      finished = true;
      editing = null;
      if (save) T.rename(task.id, input.value); else render();
    };
    input.addEventListener('keydown', event => {
      if (event.key === 'Enter') finish(true);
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
    open.forEach(task => list.appendChild(row(task)));
    if (showDone) done.forEach(task => list.appendChild(row(task)));
    $('empty').hidden = open.length > 0 || !!running || (showDone && done.length > 0);
    $('footer').hidden = done.length === 0;
    $('toggleDone').textContent = (showDone ? 'Hide ' : 'Show ') + done.length + ' done';
  }

  $('addForm').addEventListener('submit', event => {
    event.preventDefault();
    if (T.add($('addInput').value)) $('addInput').value = '';
  });
  $('addInput').addEventListener('keydown', event => { if (event.key === 'Escape') { $('addInput').value = ''; $('addInput').blur(); } });
  $('pause').addEventListener('click', () => T.pause());
  $('finish').addEventListener('click', () => { const t = T.running(); if (t) T.toggleDone(t.id); });
  $('toggleDone').addEventListener('click', () => { showDone = !showDone; render(); });
  $('clearDone').addEventListener('click', () => { T.clearDone(); showDone = false; render(); });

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
      title: task.title,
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
  const interval = setInterval(renderCurrent, 1000);
  T.load();
  render();
  resize();
  window.addEventListener('pagehide', () => { clearInterval(interval); if (island) safely(island.end()); });
})();
