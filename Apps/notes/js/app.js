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

  ICONS.limit = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"><circle cx="8" cy="8.5" r="5"/><path d="M8 5.8V8.6l1.8 1.1M6.5 1.8h3"/></svg>';
  ICONS.minus = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M3.5 8h9"/></svg>';
  ICONS.plus = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M3.5 8h9M8 3.5v9"/></svg>';
  const STEP = 15;
  const WARN_MINUTES = 15;
  const minutesText = (m) => { m = Math.round(m); return m >= 60 ? Math.floor(m / 60) + 'h' + (m % 60 ? ' ' + (m % 60) + 'm' : '') : m + 'm'; };
  /// Seconds left and over, from the seconds used and the limit in minutes.
  const leftOf = (usedSeconds, limit) => limit ? limit * 60 - usedSeconds : null;

  $('pause').innerHTML = ICONS.pause;
  $('finish').innerHTML = ICONS.check;

  let showDone = false;
  let editing = null;
  /// The task whose limit editor is open (a task id, or 'productive').
  let limitOpen = null;

  // MARK: Page

  function renderCurrent() {
    const task = T.running();
    $('current').hidden = !task;
    if (!task) return;
    const used = T.elapsed(task) / 1000;
    const left = leftOf(used, task.limit);
    $('currentTitle').textContent = task.title;
    // The big number is the time spent on the task; the limit, and what is left or over, are the line below.
    $('currentTime').textContent = T.clock(used * 1000);
    $('current').classList.toggle('over', left != null && left <= 0);
    $('current').classList.toggle('warn', left != null && left > 0 && left <= WARN_MINUTES * 60);
    const readout = $('curLimitText');
    readout.textContent = left == null ? 'No time limit' : 'Limit ' + minutesText(task.limit) + (left > 0 ? ' · left ' : ' · over by ') + T.clock(Math.abs(left) * 1000);
    readout.classList.toggle('on', left != null);
    flashOnChange('current', task.id + '|' + task.limit, readout);
    $('curEdit').textContent = limitOpen === 'current' ? 'Done' : (task.limit ? 'Change' : 'Set limit');
    fillEditor($('curEditor'), task.id + '|' + task.limit, limitOpen === 'current', () => limitEditor(task.limit, minutes => T.setLimit(task.id, minutes)));
    $('curBar').hidden = !task.limit;
    $('curBarFill').style.width = task.limit ? Math.min(100, Math.max(0, used / (task.limit * 60) * 100)) + '%' : '0';
  }

  /// "90", "45m", "1h", "1h 30m", "1:30" or "1.5h" as minutes; null when it is not a duration.
  function parseLimit(text) {
    const t = String(text || '').trim().toLowerCase().replace(/,/g, '.');
    let m;
    if ((m = t.match(/^(\d+):(\d{1,2})$/))) return Number(m[1]) * 60 + Number(m[2]);
    if ((m = t.match(/^(\d+(?:\.\d+)?)\s*h(?:ours?)?\s*(?:(\d+)\s*m?(?:in)?)?$/))) return Math.round(Number(m[1]) * 60 + Number(m[2] || 0));
    if ((m = t.match(/^(\d+)\s*m(?:in)?(?:utes?)?$/)) || (m = t.match(/^(\d+)$/))) return Number(m[1]);
    return null;
  }

  const PRESETS = [15, 30, 60, 120, 180];

  /// The limit picker: big presets, a box for any other duration ("1h 30m", "90"), and Clear. `set(minutes)` saves (0 clears).
  function limitEditor(current, set, counting) {
    const box = document.createElement('div');
    box.className = 'limit-editor';
    // Productive timer: what the clock and the limit count, the time on the whole task or only this run.
    if (counting) {
      const row = document.createElement('div');
      row.className = 'counting';
      const label = document.createElement('span');
      label.textContent = 'Count';
      row.append(label);
      [[false, 'Total time'], [true, 'This session']].forEach(([value, text]) => {
        const b = document.createElement('button');
        b.className = 'preset' + (!!prod.sessionOnly === value ? ' on' : '');
        b.textContent = text;
        b.addEventListener('click', () => setSessionOnly(value));
        row.append(b);
      });
      box.append(row);
    }
    const preset = (m) => {
      const b = document.createElement('button');
      b.className = 'preset' + (m === current ? ' on' : '');
      b.textContent = minutesText(m);
      b.addEventListener('click', () => set(m));
      return b;
    };
    PRESETS.forEach(m => box.append(preset(m)));
    const custom = document.createElement('input');
    custom.type = 'text';
    custom.className = 'custom' + (current && !PRESETS.includes(current) ? ' on' : '');
    custom.placeholder = current && !PRESETS.includes(current) ? minutesText(current) : 'Custom';
    custom.title = 'Any duration: 45, 1h 30m, 1:30';
    custom.addEventListener('keydown', event => {
      event.stopPropagation();
      if (event.key !== 'Enter') return;
      const minutes = parseLimit(custom.value);
      if (minutes && minutes > 0) set(minutes); else { custom.value = ''; custom.placeholder = 'e.g. 1h 30m'; }
    });
    box.append(custom);
    if (current) {
      const clear = document.createElement('button');
      clear.className = 'ghost clear';
      clear.textContent = 'Clear';
      clear.addEventListener('click', () => set(0));
      box.append(clear);
    }
    return box;
  }

  /// Lights the readout up for a moment when its limit changed, so the change is seen at once.
  const shown = {};
  function flashOnChange(key, value, element) {
    if (key in shown && shown[key] !== value) {
      element.classList.remove('readout-flash');
      void element.offsetWidth;
      element.classList.add('readout-flash');
    }
    shown[key] = value;
  }

  // The editors inside the cards are rebuilt only when their state changes (not every second: a box being typed in would lose focus).
  const editorKeys = {};
  function fillEditor(container, key, open, build) {
    const want = open ? key : '';
    if (editorKeys[container.id] === want) return;
    editorKeys[container.id] = want;
    container.innerHTML = '';
    if (open) container.append(build());
  }

  $('curEdit').addEventListener('click', () => { limitOpen = limitOpen === 'current' ? null : 'current'; renderCurrent(); resize(); });

  function editorRow(editor) {
    const li = document.createElement('li');
    li.className = 'limit-row';
    li.append(editor);
    return li;
  }

  function row(task) {
    const li = document.createElement('li');
    li.className = 'task' + (task.done ? ' done' : '');
    li.dataset.id = task.id;
    li.innerHTML = '<button class="check" title="' + (task.done ? 'Not done' : 'Done') + '">' + ICONS.check + '</button>' +
      '<span class="title"></span><span class="meta"><span class="spent num"></span>' +
      (task.done ? '' : '<button class="limit' + (task.limit ? ' set' : '') + '" title="Time limit">' + ICONS.limit + (task.limit ? minutesText(task.limit) : '') + '</button>' +
        '<button class="play" title="Start the timer">' + ICONS.play + '</button>') +
      '<button class="delete" title="Delete">' + ICONS.xmark + '</button></span>';
    li.querySelector('.title').textContent = task.title;
    li.querySelector('.spent').textContent = T.total(T.elapsed(task));
    li.querySelector('.check').addEventListener('click', () => T.toggleDone(task.id));
    li.querySelector('.play')?.addEventListener('click', () => T.start(task.id));
    li.querySelector('.limit')?.addEventListener('click', () => { limitOpen = limitOpen === task.id ? null : task.id; render(); });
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
    if (prod && prod.title && !prod.running) {
      list.appendChild(prodRow());
      if (limitOpen === 'productive' && prod.taskId) list.appendChild(editorRow(limitEditor(prod.limitMinutes || 0, setProdLimit, true)));
    }
    const put = task => {
      list.appendChild(row(task));
      if (limitOpen === task.id && !task.done) list.appendChild(editorRow(limitEditor(task.limit, minutes => { T.setLimit(task.id, minutes); })));
    };
    open.forEach(put);
    if (showDone) { done.forEach(task => list.appendChild(row(task))); prodDone.forEach(item => list.appendChild(prodDoneRow(item))); }
    const doneCount = done.length + prodDone.length;
    $('empty').hidden = open.length > 0 || !!running || !!(prod && prod.title) || (showDone && doneCount > 0);
    $('footer').hidden = doneCount === 0;
    $('toggleDone').textContent = (showDone ? 'Hide ' : 'Show ') + doneCount + ' done';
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
  $('clearDone').addEventListener('click', () => { T.clearDone(); if (notch?.productive) safely(notch.productive.command('clearDone')); showDone = false; render(); });

  // MARK: Productive timer (from the browser extension, through the app)

  let prod = null;
  let prodAt = 0;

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
    $('prodTime').textContent = T.clock(used * 1000);
    box.classList.toggle('over', left != null && left <= 0 && prod.running);
    box.classList.toggle('warn', left != null && left > 0 && left <= WARN_MINUTES * 60 && prod.running);
    $('prodToggle').innerHTML = prod.running ? ICONS.stop : ICONS.play;
    $('prodToggle').title = prod.running ? 'Stop the timer' : 'Resume';
    const canLimit = true;
    const readout = $('prodLimitText');
    readout.textContent = limit
      ? 'Limit ' + minutesText(limit) + (prod.ownLimit ? '' : ' (estimate)') + (left > 0 ? ' · left ' : ' · over by ') + T.clock(Math.abs(left) * 1000)
      : 'No time limit';
    readout.classList.toggle('on', !!limit);
    flashOnChange('prod', prod.taskId + '|' + limit, readout);
    $('prodBrowser').hidden = !prod.browserIcon;
    if (prod.browserIcon && $('prodBrowserIcon').dataset.src !== prod.browserIcon) { $('prodBrowserIcon').dataset.src = prod.browserIcon; $('prodBrowserIcon').src = prod.browserIcon; }
    $('prodSession').textContent = prod.sessionOnly ? 'Counts: session' : 'Counts: total';
    $('prodSession').classList.toggle('on', !!prod.sessionOnly);
    $('prodEdit').hidden = !canLimit;
    $('prodEdit').textContent = limitOpen === 'productive-card' ? 'Done' : (limit ? 'Change' : 'Set limit');
    fillEditor($('prodEditor'), prod.taskId + '|' + limit + '|' + !!prod.sessionOnly, limitOpen === 'productive-card' && canLimit, () => limitEditor(limit, setProdLimit, true));
    $('prodBar').hidden = !limit;
    $('prodBarFill').style.width = limit ? Math.min(100, Math.max(0, used / (limit * 60) * 100)) + '%' : '0';
  }

  // The stopped Productive timer, as a row of the list: the same row as any task (title, time spent, limit, start, remove)
  // with Productive's icon in the place of the check and its name under the title.
  function prodRow() {
    const li = document.createElement('li');
    li.className = 'task from-productive';
    const icon = document.createElement('img');
    icon.className = 'row-icon';
    icon.alt = '';
    if (prod.iconURL) icon.src = prod.iconURL; else icon.style.visibility = 'hidden';
    const text = document.createElement('span');
    text.className = 'title';
    text.textContent = prod.title;
    const tag = document.createElement('span');
    tag.className = 'tag';
    tag.textContent = 'Productive' + (prod.number ? ' ' + prod.number : '');
    text.appendChild(tag);
    const meta = document.createElement('span');
    meta.className = 'meta';
    const spent = document.createElement('span');
    spent.className = 'spent num';
    spent.textContent = T.total((prod.usedSeconds || 0) * 1000);
    meta.append(spent);
    if (prod.browserIcon) {
      const browser = document.createElement('button');
      browser.className = 'row-browser';
      browser.title = "Open the task's tab in the browser";
      const img = document.createElement('img');
      img.src = prod.browserIcon;
      img.alt = '';
      browser.append(img);
      browser.addEventListener('click', () => safely(notch.productive.command('open')));
      meta.append(browser);
    }
    if (prod.taskId) {
      const limit = document.createElement('button');
      limit.className = 'limit' + (prod.limitMinutes ? ' set' : '');
      limit.title = 'Time limit' + (prod.limitMinutes && !prod.ownLimit ? ' (the estimate from Productive)' : '');
      limit.innerHTML = ICONS.limit + (prod.limitMinutes ? minutesText(prod.limitMinutes) : '');
      limit.addEventListener('click', () => { limitOpen = limitOpen === 'productive' ? null : 'productive'; render(); });
      meta.append(limit);
    }
    // Done here: the task goes to the done list below; Productive itself is not changed (its statuses are custom).
    const done = document.createElement('button');
    done.className = 'done-btn';
    done.title = 'Mark done';
    done.innerHTML = ICONS.check;
    done.addEventListener('click', () => safely(notch.productive.command('done')));
    const play = document.createElement('button');
    play.className = 'play';
    play.title = 'Resume in Productive';
    play.innerHTML = ICONS.play;
    play.addEventListener('click', () => safely(notch.productive.command('resume')));
    // Productive's own statuses are custom, so removing only takes it off this list.
    const remove = document.createElement('button');
    remove.className = 'delete';
    remove.title = 'Remove from here';
    remove.innerHTML = ICONS.xmark;
    remove.addEventListener('click', () => safely(notch.productive.command('dismiss')));
    meta.append(done, play, remove);
    li.append(icon, text, meta);
    // Clicking the row goes to Productive (its tab in the browser).
    li.style.cursor = 'pointer';
    li.title = 'Open in Productive';
    li.addEventListener('click', event => { if (!event.target.closest('button')) safely(notch.productive.command('open')); });
    return li;
  }

  /// A Productive task marked done here: in the done list, struck through, with its tag and a way back.
  function prodDoneRow(item) {
    const li = document.createElement('li');
    li.className = 'task done from-productive';
    const icon = document.createElement('img');
    icon.className = 'row-icon';
    icon.alt = '';
    if (item.iconURL) icon.src = item.iconURL; else icon.style.visibility = 'hidden';
    const text = document.createElement('span');
    text.className = 'title';
    text.textContent = item.title;
    const tag = document.createElement('span');
    tag.className = 'tag';
    tag.textContent = 'Productive' + (item.number ? ' ' + item.number : '');
    text.appendChild(tag);
    const meta = document.createElement('span');
    meta.className = 'meta';
    const spent = document.createElement('span');
    spent.className = 'spent num';
    spent.textContent = T.total((item.spentSeconds || 0) * 1000);
    const undo = document.createElement('button');
    undo.className = 'play';
    undo.title = 'Not done';
    undo.innerHTML = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path d="M5 3L2.5 5.5 5 8M2.8 5.5H9a4 4 0 0 1 0 8H6"/></svg>';
    undo.addEventListener('click', () => safely(notch.productive.command('undone', item.key)));
    meta.append(spent, undo);
    li.append(icon, text, meta);
    return li;
  }

  let prodDone = [];

  function takeProd(snapshot) {
    prodDone = (snapshot && snapshot.done) || [];
    prod = snapshot && !snapshot.none ? snapshot : null;
    prodAt = Date.now();
    renderProd();
    render();
  }

  function setProdLimit(minutes) { setLimit(minutes); }

  function setLimit(minutes) {
    if (!prod || !prod.taskId) return;
    prod.limitMinutes = minutes || prod.estimateMinutes || 0;
    prod.ownLimit = !!minutes;
    renderProd();
    render();
    safely(notch.productive.setLimit(prod.taskId, minutes || 0).then(() => notch.productive.get()).then(takeProd));
  }
  $('prodBrowser').addEventListener('click', () => safely(notch.productive.command('open')));
  function setSessionOnly(on) {
    if (!prod || !prod.taskId) return;
    prod.sessionOnly = !!on;
    renderProd();
    render();
    safely(notch.productive.command('sessionOnly', prod.taskId, prod.sessionOnly).then(() => notch.productive.get()).then(takeProd));
  }
  $('prodSession').addEventListener('click', () => setSessionOnly(!(prod && prod.sessionOnly)));
  $('prodEdit').addEventListener('click', () => { limitOpen = limitOpen === 'productive-card' ? null : 'productive-card'; renderProd(); resize(); });
  $('prod').querySelector('.prod-main').addEventListener('click', event => { if (!event.target.closest('button')) safely(notch.productive.command('open')); });
  $('prod').querySelector('.prod-main').style.cursor = 'pointer';
  $('prodDone').innerHTML = ICONS.check;
  $('prodDone').addEventListener('click', () => safely(notch.productive.command('done')));
  $('prodToggle').addEventListener('click', () => { if (prod) safely(notch.productive.command(prod.running ? 'stop' : 'resume')); });
  if (notch?.productive) {
    notch.surfaces.on((event) => { if (event.type === 'productive') takeProd(event.data); });
    safely(notch.productive.get().then(takeProd));
  }

  // MARK: Closed island: the running task counts up (the host draws the time from startedAt)

  let last = '';
  let alertToken = '';
  let alertShown = false;

  function limitAlert(task, left) {
    if (!island) return;
    const token = task && task.limit ? task.id + '|' + task.limit : '';
    if (!task || !task.limit || left > 0) {
      if (alertShown) { alertShown = false; safely(island.end('limit')); }
      if (left > 0) alertToken = '';
      return;
    }
    // Once per task and limit; "+15 min" makes a new limit, which can run out again.
    if (alertToken === token) return;
    alertToken = token;
    alertShown = true;
    safely(island.update({
      id: 'limit', level: 'attention', title: 'Time is up: ' + task.title.replace(/\s+/g, ' '),
      subtitle: 'Over the limit of ' + minutesText(task.limit), icon: 'exclamationmark.circle.fill', tint: '#F0584D',
      // The time spent keeps counting on the alert: it takes the notch while it waits.
      startedAt: task.startedAt - task.spent,
      actions: [{ id: 'pause', title: 'Pause', icon: 'pause.fill' }, { id: 'extend', title: '+15 min', icon: 'plus' }]
    }));
  }

  function publish() {
    if (!island) return;
    const task = T.running();
    if (!task) {
      if (last) { last = ''; alertShown = false; alertToken = ''; safely(island.end()); }
      return;
    }
    const used = T.elapsed(task) / 1000;
    const left = leftOf(used, task.limit);
    const status = {
      title: task.title.replace(/\s+/g, ' '),
      icon: 'checklist',
      startedAt: task.startedAt - task.spent,
      tint: '#5B9DFF',
      actions: [
        { id: 'pause', title: 'Pause', icon: 'pause.fill' },
        { id: 'done', title: 'Done', icon: 'checkmark' }
      ]
    };
    if (task.limit) {
      // The clock is the time spent (counting up); the limit shows as the ring, the line under the title and the colour.
      status.progress = Math.min(1, Math.max(0, used / (task.limit * 60)));
      if (left > 0) {
        status.subtitle = 'Left ' + minutesText(Math.ceil(left / 60)) + ' · limit ' + minutesText(task.limit);
        status.tint = left <= WARN_MINUTES * 60 ? '#F5B63D' : '#5B9DFF';
      } else {
        status.subtitle = 'Over by ' + minutesText(Math.ceil(-left / 60)) + ' · limit ' + minutesText(task.limit);
        status.tint = '#F0584D';
      }
    }
    limitAlert(task, left == null ? 1 : left);
    // The clock is drawn by the island from startedAt; only what changes between calls is compared.
    const compare = JSON.stringify(status);
    if (compare !== last) { last = compare; safely(island.update(status)); }
  }

  if (island) {
    island.on('action', event => {
      const task = T.running();
      if (!task) return;
      if (event.id === 'pause') T.pause(task.id);
      if (event.id === 'done') T.toggleDone(task.id);
      if (event.id === 'extend') T.setLimit(task.id, Math.max(task.limit || 0, Math.ceil(T.elapsed(task) / 60000)) + STEP);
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
  const publishing = setInterval(publish, 10000);
  T.load();
  render();
  resize();
  document.addEventListener('visibilitychange', () => { if (document.hidden) T.flush(); });
  window.addEventListener('pagehide', () => { T.flush(); clearInterval(interval); clearInterval(publishing); if (island) safely(island.end()); });
})();
