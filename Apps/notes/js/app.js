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
  ICONS.back = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M10 3.5L5.5 8 10 12.5"/></svg>';
  ICONS.pencil = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M10.5 2.8l2.7 2.7-7.4 7.4-3.3.6.6-3.3 7.4-7.4Z"/></svg>';
  ICONS.clock = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><circle cx="8" cy="8" r="5.6"/><path d="M8 4.8V8l2.2 1.4"/></svg>';
  ICONS.trash = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M2.8 4.2h10.4M6.2 4.2V2.8h3.6v1.4M4.2 4.2l.6 8.4h6.4l.6-8.4M6.7 6.8v4M9.3 6.8v4"/></svg>';
  ICONS.tag = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M2.6 8.2V3.4c0-.4.4-.8.8-.8h4.8l5.2 5.2-5.1 5.1L2.6 8.2Z"/><circle cx="5.6" cy="5.6" r="1" fill="currentColor" stroke="none"/></svg>';
  ICONS.undo = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M5 3L2.5 5.5 5 8M2.8 5.5H9a4 4 0 0 1 0 8H6"/></svg>';
  ICONS.external = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M9.5 2.8h3.7v3.7M13.2 2.8 7.4 8.6M11.2 9v3.2c0 .5-.4.9-.9.9H3.8a.9.9 0 0 1-.9-.9V5.7c0-.5.4-.9.9-.9H7"/></svg>';
  ICONS.note = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M3.5 2.8h9v10.4h-9zM5.7 6h4.6M5.7 8.4h4.6M5.7 10.8h2.6"/></svg>';
  ICONS.link = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M6.8 9.2a2.6 2.6 0 0 0 3.7 0l2.2-2.2a2.6 2.6 0 0 0-3.7-3.7l-.8.8M9.2 6.8a2.6 2.6 0 0 0-3.7 0L3.3 9a2.6 2.6 0 0 0 3.7 3.7l.8-.8"/></svg>';
  ICONS.listBullets = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><path d="M6.2 4h7M6.2 8h7M6.2 12h7"/><circle cx="3" cy="4" r=".8" fill="currentColor"/><circle cx="3" cy="8" r=".8" fill="currentColor"/><circle cx="3" cy="12" r=".8" fill="currentColor"/></svg>';
  ICONS.listNumbers = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><path d="M7 4h6.5M7 8h6.5M7 12h6.5"/><path d="M2.4 3.2l.9-.5v3M2.3 9.6c.2-.5 1.7-.8 1.7.2 0 .7-1.7 1-1.7 1.9h1.8" stroke-width="1"/></svg>';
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
    const currentKey = [task.id, task.priority, task.type, task.notes ? 1 : 0, JSON.stringify(T.badges('priority')), JSON.stringify(T.badges('type'))].join('|');
    if ($('currentBadges').dataset.key !== currentKey) { $('currentBadges').dataset.key = currentKey; fillBadges($('currentBadges'), task); }
    // The big number is the time spent on the task; the limit, and what is left or over, are the line below.
    $('currentTime').textContent = T.clock(used * 1000);
    $('current').classList.toggle('over', left != null && left <= 0);
    $('current').classList.toggle('warn', left != null && left > 0 && left <= WARN_MINUTES * 60);
    const readout = $('curLimitText');
    readout.textContent = left == null ? 'No time limit' : 'Limit ' + minutesText(task.limit) + (left > 0 ? ' · left ' : ' · over by ') + T.clock(Math.abs(left) * 1000);
    readout.classList.toggle('on', left != null);
    flashOnChange('current', task.id + '|' + task.limit, readout);
    $('curEdit').textContent = limitOpen === 'current' ? 'Done' : (task.limit ? 'Change' : 'Set limit');
    fillEditor($('curEditor'), task.id + '|' + task.limit, limitOpen === 'current', () => limitEditor(task.limit, minutes => { closeLimit(); T.setLimit(task.id, minutes); }));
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
    const badges = document.createElement('div');
    badges.className = 'badges';
    fillBadges(badges, task);
    // The title and its badges are one block; the actions of the row sit over its right edge on hover.
    const title = li.querySelector('.title');
    const body = document.createElement('div');
    body.className = 'body';
    title.replaceWith(body);
    body.append(title);
    if (!badges.hidden) body.append(badges);
    wrapActs(li.querySelector('.meta'));
    return li;
  }

  /// The buttons of a row go in one group that floats over the row's right edge on hover (no room is kept for them, so
  /// titles get the whole row and the time stays at the edge). A limit that is set stays on show as a chip.
  function wrapActs(meta) {
    const acts = document.createElement('span');
    acts.className = 'acts';
    for (const button of [...meta.querySelectorAll(':scope > button')]) {
      if (!button.classList.contains('set')) acts.append(button);
    }
    if (acts.children.length) meta.append(acts);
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
      if (limitOpen === task.id && !task.done) list.appendChild(editorRow(limitEditor(task.limit, minutes => { closeLimit(); T.setLimit(task.id, minutes); })));
    };
    open.forEach(put);
    if (showDone) { done.forEach(task => list.appendChild(row(task))); prodDone.forEach(item => list.appendChild(prodDoneRow(item))); }
    const doneCount = done.length + prodDone.length;
    $('empty').hidden = open.length > 0 || !!running || !!(prod && prod.title) || (showDone && doneCount > 0);
    $('toggleDone').hidden = doneCount === 0;
    $('clearDone').hidden = doneCount === 0;
    $('toggleDone').textContent = (showDone ? 'Hide ' : 'Show ') + doneCount + ' done';
    markMore();
  }

  /// Fades the list's bottom edge while there are rows below the visible ones.
  function markMore() {
    const list = $('tasks');
    list.classList.toggle('more', list.scrollHeight - list.clientHeight - list.scrollTop > 4);
  }
  $('tasks').addEventListener('scroll', markMore, { passive: true });
  new ResizeObserver(markMore).observe($('tasks'));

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
    wrapActs(meta);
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
    wrapActs(meta);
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

  function setProdLimit(minutes) { closeLimit(); setLimit(minutes); }

  /// A limit editor closes once a limit is chosen, on Esc, and on a click outside it.
  function closeLimit() {
    if (!limitOpen) return;
    limitOpen = null;
    render();
    renderCurrent();
    renderProd();
    resize();
  }
  document.addEventListener('keydown', event => { if (event.key === 'Escape' && limitOpen) closeLimit(); });
  document.addEventListener('mousedown', event => {
    if (limitOpen && !event.target.closest('.limit-editor, .limit, #prodEdit, #curEdit')) closeLimit();
  });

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

  // MARK: Badges on rows and cards

  const badgeEl = (option, text) => {
    const span = document.createElement('span');
    span.className = 'badge';
    span.style.setProperty('--c', option.color);
    span.textContent = text || option.label;
    return span;
  };

  /// Priority and type pills, and a note mark when the task has notes. Hidden when there is nothing to show.
  function fillBadges(box, task) {
    box.innerHTML = '';
    const items = [T.badgeOf(task, 'priority'), T.badgeOf(task, 'type')].filter(Boolean);
    items.forEach(option => box.append(badgeEl(option)));
    if (task.notes) {
      const note = document.createElement('button');
      note.className = 'note-mark';
      note.title = plainNotes(task.notes).slice(0, 240) || 'Notes';
      note.innerHTML = ICONS.note;
      note.addEventListener('click', event => { event.stopPropagation(); openEditor(task.id); });
      box.append(note);
    }
    box.hidden = box.childNodes.length === 0;
  }

  function plainNotes(html) {
    return String(html || '').replace(/<\/(p|li|h3)>|<br>/gi, ' ').replace(/<[^>]*>/g, '').replace(/&nbsp;/g, ' ').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&').replace(/\s+/g, ' ').trim();
  }

  // MARK: Panel (the editor and the badge settings replace the list while open)

  let panelOpen = false;

  function showPanel(content) {
    const panel = $('panel');
    panel.innerHTML = '';
    panel.append(content);
    panelOpen = true;
    $('app').classList.add('paneled');
    // Keys typed in the panel are the panel's: the island must not take them.
    panel.onkeydown = event => event.stopPropagation();
    resize();
  }

  function closePanel() {
    if (!panelOpen) return;
    panelOpen = false;
    editing = null;
    document.removeEventListener('selectionchange', syncToolbar);
    $('panel').innerHTML = '';
    $('app').classList.remove('paneled');
    render();
    renderCurrent();
    renderProd();
    resize();
  }

  function make(tag, className, text) {
    const element = document.createElement(tag);
    if (className) element.className = className;
    if (text != null) element.textContent = text;
    return element;
  }

  function iconButton(icon, title, className, handler) {
    const button = make('button', className);
    button.innerHTML = icon;
    button.title = title;
    button.addEventListener('click', handler);
    return button;
  }

  function panelHead(title, back, extra) {
    const head = make('div', 'panel-head');
    head.append(iconButton(ICONS.back, 'Back', 'round ghost', back), make('span', 'panel-title', title));
    if (extra) head.append(extra);
    return head;
  }

  /// Chips of one badge kind for a task: tap to set, tap again to clear. `done()` runs after a change.
  function chipsRow(task, kind, label, done) {
    const row = make('div', 'chips');
    row.append(make('span', 'chips-label', label));
    const current = () => T.all().find(t => t.id === task.id) || task;
    const build = () => {
      for (const old of row.querySelectorAll('.chip')) old.remove();
      const options = T.badges(kind);
      if (!options.length) row.append(Object.assign(make('span', 'chip empty', 'None defined'), {}));
      for (const option of options) {
        const chip = make('button', 'chip' + (current()[kind] === option.id ? ' on' : ''), option.label);
        chip.style.setProperty('--c', option.color);
        chip.addEventListener('click', () => {
          T.setBadge(task.id, kind, current()[kind] === option.id ? null : option.id);
          build();
          if (done) done();
        });
        row.append(chip);
      }
    };
    build();
    return row;
  }

  // MARK: Rich text editor

  let savedRange = null;
  let editorBody = null;
  let toolbarButtons = [];

  const RICH = [
    { id: 'bold', title: 'Bold (⌘B)', html: '<b>B</b>', state: 'bold', run: () => document.execCommand('bold') },
    { id: 'italic', title: 'Italic (⌘I)', html: '<i>I</i>', state: 'italic', run: () => document.execCommand('italic') },
    { id: 'underline', title: 'Underline (⌘U)', html: '<u>U</u>', state: 'underline', run: () => document.execCommand('underline') },
    { id: 'strike', title: 'Strikethrough', html: '<s>S</s>', state: 'strikeThrough', run: () => document.execCommand('strikeThrough') },
    { id: 'ul', title: 'Bulleted list', html: ICONS.listBullets, state: 'insertUnorderedList', run: () => document.execCommand('insertUnorderedList') },
    { id: 'ol', title: 'Numbered list', html: ICONS.listNumbers, state: 'insertOrderedList', run: () => document.execCommand('insertOrderedList') },
    { id: 'link', title: 'Link', html: ICONS.link, run: null },
    { id: 'code', title: 'Code', html: '<span class="mono">&lt;/&gt;</span>', run: () => toggleCode() }
  ];

  function selectionInBody() {
    const selection = window.getSelection();
    return selection && selection.rangeCount && editorBody && editorBody.contains(selection.getRangeAt(0).commonAncestorContainer) ? selection : null;
  }

  function enclosing(tag) {
    const selection = selectionInBody();
    if (!selection) return null;
    let node = selection.getRangeAt(0).commonAncestorContainer;
    if (node.nodeType !== 1) node = node.parentElement;
    const found = node && node.closest(tag);
    return found && editorBody.contains(found) ? found : null;
  }

  function toggleCode() {
    const selection = selectionInBody();
    if (!selection) return;
    const code = enclosing('code');
    if (code) {
      const fragment = document.createDocumentFragment();
      while (code.firstChild) fragment.appendChild(code.firstChild);
      code.replaceWith(fragment);
      return;
    }
    const range = selection.getRangeAt(0);
    if (range.collapsed) return;
    const element = document.createElement('code');
    try {
      element.appendChild(range.extractContents());
      range.insertNode(element);
      selection.removeAllRanges();
      const after = document.createRange();
      after.selectNodeContents(element);
      selection.addRange(after);
    } catch (e) { console.error(e); }
  }

  function syncToolbar() {
    if (!editorBody || !selectionInBody()) return;
    for (const { item, button } of toolbarButtons) {
      let on = false;
      try {
        if (item.id === 'code') on = !!enclosing('code');
        else if (item.id === 'link') on = !!enclosing('a');
        else if (item.state) on = document.queryCommandState(item.state);
      } catch (e) { /* not supported */ }
      button.classList.toggle('on', on);
    }
  }

  function openEditor(id) {
    const task = T.all().find(t => t.id === id);
    if (!task) return;
    closeMenu();
    limitOpen = null;
    editing = id;
    const wrap = make('div', 'editor');
    const save = make('button', 'primary save', 'Save');
    const finish = (store) => {
      if (store) T.update(id, { title: titleBox.value, notes: editorBody.innerHTML });
      editorBody = null;
      toolbarButtons = [];
      closePanel();
    };
    save.addEventListener('click', () => finish(true));
    wrap.append(panelHead('Edit task', () => finish(false), save));

    const titleBox = make('textarea', 'title-input ed-title');
    titleBox.rows = 1;
    titleBox.maxLength = 1000;
    titleBox.value = task.title;
    titleBox.placeholder = 'Title';
    titleBox.addEventListener('input', () => grow(titleBox));
    wrap.append(titleBox);

    const bar = make('div', 'rt-bar');
    toolbarButtons = [];
    const linkRow = make('div', 'link-row');
    linkRow.hidden = true;
    const linkInput = make('input');
    linkInput.type = 'text';
    linkInput.placeholder = 'https://…';
    const linkApply = make('button', 'preset', 'Apply');
    linkRow.append(linkInput, linkApply);
    const applyLink = () => {
      let url = linkInput.value.trim();
      if (url && !/^https?:\/\//i.test(url)) url = 'https://' + url;
      linkRow.hidden = true;
      editorBody.focus();
      if (savedRange) { const selection = window.getSelection(); selection.removeAllRanges(); selection.addRange(savedRange); }
      if (/^https?:\/\/[^\s"'<>]+$/i.test(url)) document.execCommand('createLink', false, url);
      resize();
    };
    linkApply.addEventListener('click', applyLink);
    linkInput.addEventListener('keydown', event => {
      event.stopPropagation();
      if (event.key === 'Enter') { event.preventDefault(); applyLink(); }
      if (event.key === 'Escape') { event.preventDefault(); linkRow.hidden = true; editorBody.focus(); resize(); }
    });
    for (const item of RICH) {
      const button = make('button', 'rt');
      button.innerHTML = item.html;
      button.title = item.title;
      // The editor keeps its selection while a toolbar button is pressed.
      button.addEventListener('mousedown', event => event.preventDefault());
      button.addEventListener('click', () => {
        if (!editorBody) return;
        if (item.id === 'link') {
          const existing = enclosing('a');
          if (existing) { document.execCommand('unlink'); syncToolbar(); return; }
          const selection = selectionInBody();
          savedRange = selection ? selection.getRangeAt(0).cloneRange() : null;
          linkRow.hidden = !linkRow.hidden;
          if (!linkRow.hidden) { linkInput.value = ''; linkInput.focus(); }
          resize();
          return;
        }
        editorBody.focus();
        item.run();
        syncToolbar();
      });
      toolbarButtons.push({ item, button });
      bar.append(button);
    }
    wrap.append(bar, linkRow);

    editorBody = make('div', 'rt-body');
    editorBody.contentEditable = 'true';
    editorBody.dataset.placeholder = 'Notes';
    editorBody.innerHTML = task.notes || '';
    // Pasted text comes in plain: no styles from other pages.
    editorBody.addEventListener('paste', event => {
      event.preventDefault();
      const text = (event.clipboardData || window.clipboardData).getData('text/plain');
      document.execCommand('insertText', false, text);
    });
    // A link in the notes opens in the browser, not in the island.
    editorBody.addEventListener('click', event => {
      const link = event.target.closest && event.target.closest('a');
      if (link && (event.metaKey || event.ctrlKey)) { event.preventDefault(); safely(notch?.openURL(link.href)); }
    });
    editorBody.addEventListener('input', resize);
    wrap.append(editorBody);

    // Esc must not throw a long note away: with unsaved changes the first Esc only asks, the second discards.
    let dirty = false, armed = false;
    const touched = () => { dirty = true; armed = false; };
    titleBox.addEventListener('input', touched);
    editorBody.addEventListener('input', touched);
    const onKey = event => {
      if (event.isComposing || event.keyCode === 229) return;
      if (event.key === 'Enter' && (event.metaKey || event.ctrlKey)) { event.preventDefault(); finish(true); }
      else if (event.key === 'Escape') {
        event.preventDefault();
        if (!dirty || armed) { finish(false); return; }
        armed = true;
        hint.textContent = 'Unsaved changes: Esc again discards, ⌘↩ saves';
      }
    };
    titleBox.addEventListener('keydown', event => {
      if (event.isComposing || event.keyCode === 229) return;
      onKey(event);
      if (event.key === 'Enter' && !event.metaKey && !event.ctrlKey) { event.preventDefault(); editorBody.focus(); }
    });
    editorBody.addEventListener('keydown', onKey);

    wrap.append(chipsRow(task, 'priority', 'Priority'), chipsRow(task, 'type', 'Type'));
    const hint = make('div', 'hint caption', '⌘↩ saves · Esc cancels · ⌘-click opens a link');
    wrap.append(hint);

    showPanel(wrap);
    grow(titleBox);
    document.addEventListener('selectionchange', syncToolbar);
    editorBody.focus();
    const range = document.createRange();
    range.selectNodeContents(editorBody);
    range.collapse(false);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
  }

  // MARK: Badge settings

  function openBadges() {
    closeMenu();
    limitOpen = null;
    editing = 'badges';
    const wrap = make('div', 'badge-settings');
    const reset = make('button', 'ghost link', 'Defaults');
    reset.title = 'Back to Low / Medium / High / Urgent and Work / Personal';
    reset.addEventListener('click', () => { T.resetBadges(); build(); });
    const build = () => {
      wrap.innerHTML = '';
      wrap.append(panelHead('Badges', closePanel, reset));
      for (const [kind, label] of [['priority', 'Priority'], ['type', 'Type']]) {
        const section = make('div', 'bs-section');
        section.append(make('div', 'caption', label));
        for (const option of T.badges(kind)) section.append(badgeRow(kind, option));
        section.append(addRow(kind));
        wrap.append(section);
      }
      resize();
    };
    const badgeRow = (kind, option) => {
      const row = make('div', 'bs-row');
      const dot = make('button', 'swatch-dot');
      dot.style.setProperty('--c', option.color);
      dot.title = 'Colour';
      const input = make('input');
      input.type = 'text';
      input.value = option.label;
      input.maxLength = 24;
      const commit = () => { if (input.value.trim() && input.value.trim() !== option.label) T.updateBadge(kind, option.id, { label: input.value }); };
      input.addEventListener('keydown', event => { event.stopPropagation(); if (event.key === 'Enter') { commit(); input.blur(); } });
      input.addEventListener('blur', commit);
      const remove = iconButton(ICONS.xmark, 'Delete: tasks that have it lose it', 'round ghost small', () => { T.removeBadge(kind, option.id); build(); });
      row.append(dot, input, remove);
      const swatches = swatchRow(color => { T.updateBadge(kind, option.id, { color }); build(); }, option.color);
      swatches.hidden = true;
      dot.addEventListener('click', () => { swatches.hidden = !swatches.hidden; resize(); });
      const group = make('div', 'bs-item');
      group.append(row, swatches);
      return group;
    };
    const addRow = kind => {
      const row = make('div', 'bs-row add');
      let color = T.PRESET_COLORS[(T.badges(kind).length + 1) % T.PRESET_COLORS.length];
      const dot = make('button', 'swatch-dot');
      dot.style.setProperty('--c', color);
      const input = make('input');
      input.type = 'text';
      input.placeholder = 'New ' + kind + ' badge';
      input.maxLength = 24;
      const add = () => { if (T.addBadge(kind, input.value, color)) build(); };
      input.addEventListener('keydown', event => { event.stopPropagation(); if (event.key === 'Enter') add(); });
      const plus = iconButton(ICONS.plus, 'Add', 'round ghost small', add);
      row.append(dot, input, plus);
      const swatches = swatchRow(picked => { color = picked; dot.style.setProperty('--c', picked); swatches.hidden = true; resize(); }, color);
      swatches.hidden = true;
      dot.addEventListener('click', () => { swatches.hidden = !swatches.hidden; resize(); });
      const group = make('div', 'bs-item');
      group.append(row, swatches);
      return group;
    };
    build();
    showPanel(wrap);
  }

  function swatchRow(pick, current) {
    const row = make('div', 'swatches');
    for (const color of T.PRESET_COLORS) {
      const swatch = make('button', 'swatch' + (color === current ? ' on' : ''));
      swatch.style.setProperty('--c', color);
      swatch.addEventListener('click', () => pick(color));
      row.append(swatch);
    }
    return row;
  }

  // MARK: Right-click menu

  const menuBox = $('menu');
  let menuOpen = false;

  function closeMenu() {
    if (!menuOpen) return;
    menuOpen = false;
    menuBox.hidden = true;
    menuBox.innerHTML = '';
    $('app').style.minHeight = '';
  }

  function placeMenu(x, y) {
    menuBox.hidden = false;
    menuBox.style.left = '0px';
    menuBox.style.top = '0px';
    const width = menuBox.offsetWidth, height = menuBox.offsetHeight;
    const pad = 8;
    const left = Math.max(pad, Math.min(x, window.innerWidth - width - pad));
    // The page is only as tall as its content: it grows to hold a tall menu.
    $('app').style.minHeight = Math.min(480, y + height + pad) + 'px';
    const room = Math.max(window.innerHeight, Math.min(480, y + height + pad));
    const top = Math.max(pad, Math.min(y, room - height - pad));
    menuBox.style.left = left + 'px';
    menuBox.style.top = top + 'px';
    menuOpen = true;
    resize();
  }

  function menuItem(icon, label, handler, options = {}) {
    const button = make('button', 'menu-item' + (options.danger ? ' danger' : ''));
    const mark = make('span', 'menu-icon');
    mark.innerHTML = icon;
    button.append(mark, make('span', 'menu-label', label));
    if (options.hint) button.append(make('span', 'menu-hint', options.hint));
    button.addEventListener('click', () => { closeMenu(); handler(); });
    return button;
  }

  const menuSeparator = () => make('div', 'menu-sep');

  function openMenu(items, x, y) {
    menuOpen = false;
    menuBox.innerHTML = '';
    for (const item of items) menuBox.append(item);
    placeMenu(x, y);
  }

  /// "Edit timer": the menu turns into a small form for the time spent on the task.
  function timerForm(task, x, y) {
    const form = make('div', 'menu-form');
    form.append(make('div', 'caption', 'Time spent'));
    const input = make('input');
    input.type = 'text';
    input.placeholder = 'e.g. 45, 1h 30m, 1:30';
    const minutes = Math.round(T.elapsed(task) / 60000);
    input.value = minutesText(minutes) === '0m' ? '0' : minutesText(minutes);
    const apply = () => {
      const value = parseLimit(input.value);
      if (value == null) { input.value = ''; input.placeholder = 'Use 45, 1h 30m or 1:30'; return; }
      closeMenu();
      T.setSpent(task.id, value * 60000);
    };
    const nudges = make('div', 'nudges');
    for (const step of [-15, -5, 5, 15]) {
      const button = make('button', 'preset', (step > 0 ? '+' : '−') + Math.abs(step) + 'm');
      button.addEventListener('click', () => {
        const current = parseLimit(input.value);
        const next = Math.max(0, (current == null ? minutes : current) + step);
        input.value = next ? minutesText(next) : '0';
      });
      nudges.append(button);
    }
    input.addEventListener('keydown', event => {
      event.stopPropagation();
      if (event.key === 'Enter') { event.preventDefault(); apply(); }
      if (event.key === 'Escape') { event.preventDefault(); closeMenu(); }
    });
    const ok = make('button', 'primary', 'Set time');
    ok.addEventListener('click', apply);
    form.append(input, nudges, ok);
    openMenu([form], x, y);
    input.focus();
    input.select();
  }

  function badgeChips(task, x, y) {
    const wrap = make('div', 'menu-chips');
    wrap.append(chipsRow(task, 'priority', 'Priority'), chipsRow(task, 'type', 'Type'));
    return wrap;
  }

  function taskMenu(task, x, y) {
    const running = task.startedAt && !task.done;
    const items = [
      menuItem(ICONS.pencil, 'Edit task…', () => openEditor(task.id), { hint: 'Rich text' }),
      menuItem(ICONS.clock, 'Edit timer…', () => timerForm(task, x, y)),
    ];
    if (!task.done) {
      items.push(menuItem(ICONS.limit, task.limit ? 'Edit limit · ' + minutesText(task.limit) : 'Set time limit…',
        () => { limitOpen = running ? 'current' : task.id; render(); renderCurrent(); resize(); }));
      items.push(running ? menuItem(ICONS.pause, 'Pause timer', () => T.pause(task.id)) : menuItem(ICONS.play, 'Start timer', () => T.start(task.id)));
    }
    items.push(menuItem(task.done ? ICONS.undo : ICONS.check, task.done ? 'Mark as not done' : 'Mark as done', () => T.toggleDone(task.id)));
    items.push(menuSeparator(), badgeChips(task), menuSeparator(),
      menuItem(ICONS.tag, 'Configure badges…', openBadges),
      menuItem(ICONS.trash, 'Delete task', () => T.remove(task.id), { danger: true }));
    openMenu(items, x, y);
  }

  function prodMenu(x, y, card) {
    if (!prod) return;
    const items = [menuItem(ICONS.external, 'Open in Productive', () => safely(notch.productive.command('open')))];
    if (prod.taskId) {
      items.push(menuItem(ICONS.limit, prod.limitMinutes ? 'Edit limit · ' + minutesText(prod.limitMinutes) : 'Set time limit…',
        () => { limitOpen = card ? 'productive-card' : 'productive'; render(); renderProd(); resize(); }));
      items.push(menuItem(ICONS.clock, prod.sessionOnly ? 'Count total time' : 'Count this session only', () => setSessionOnly(!prod.sessionOnly)));
    }
    items.push(prod.running
      ? menuItem(ICONS.stop, 'Stop timer', () => safely(notch.productive.command('stop')))
      : menuItem(ICONS.play, 'Resume timer', () => safely(notch.productive.command('resume'))));
    items.push(menuItem(ICONS.check, 'Mark as done', () => safely(notch.productive.command('done'))),
      menuSeparator(), menuItem(ICONS.tag, 'Configure badges…', openBadges),
      menuItem(ICONS.xmark, 'Remove from here', () => safely(notch.productive.command('dismiss')), { danger: true }));
    openMenu(items, x, y);
  }

  document.addEventListener('contextmenu', event => {
    const target = event.target;
    // The text boxes keep the system's own menu (copy, paste).
    if (target.closest && target.closest('input, textarea, [contenteditable="true"]')) return;
    event.preventDefault();
    if (panelOpen) { closeMenu(); return; }
    const x = event.clientX, y = event.clientY;
    const find = id => T.all().find(t => t.id === id);
    const li = target.closest('li.task');
    if (li && li.dataset.id && find(li.dataset.id)) { taskMenu(find(li.dataset.id), x, y); return; }
    if (target.closest('#current')) { const task = T.running(); if (task) taskMenu(task, x, y); return; }
    if (target.closest('#prod') || (li && li.classList.contains('from-productive') && !li.classList.contains('done'))) {
      prodMenu(x, y, !!target.closest('#prod'));
      return;
    }
    closeMenu();
  });
  // The menu goes away on a click elsewhere, Esc, scrolling or when the page loses the pointer.
  document.addEventListener('pointerdown', event => { if (menuOpen && !menuBox.contains(event.target)) closeMenu(); }, true);
  document.addEventListener('keydown', event => { if (menuOpen && event.key === 'Escape') { event.preventDefault(); closeMenu(); } }, true);
  window.addEventListener('scroll', closeMenu, true);
  window.addEventListener('blur', closeMenu);
  $('tasks').addEventListener('wheel', closeMenu, { passive: true });
  $('badgesBtn').addEventListener('click', openBadges);

  // MARK: Big view (the host makes the island a large fixed window and says so)

  let big = false;
  function setBig(value) {
    value = !!value;
    if (value === big) return;
    big = value;
    document.documentElement.classList.toggle('big', big);
    lastHeight = 0;
    closeMenu();
    setTimeout(resize, 0);
  }
  if (island) {
    if (island.view) safely(island.view().then(state => setBig(state && state.big)));
    island.on('view', state => setBig(state && state.big));
  }

  // MARK: Focus from the Time log: a task is scrolled to and lit up

  function focusTask(key) {
    const task = (key === 'main' || key === 'limit' || !key) ? T.running() : T.all().find(t => t.id === key);
    if (!task) return;
    closeMenu();
    // An open editor holds a draft: a click in the Time log must not wipe it.
    if (panelOpen && editorBody) return;
    if (panelOpen) closePanel();
    if (task.done && !showDone) { showDone = true; render(); }
    const target = T.running() === task ? $('current') : $('tasks').querySelector('[data-id="' + task.id + '"]');
    if (!target) return;
    target.scrollIntoView({ block: 'center', behavior: 'smooth' });
    target.classList.remove('flash');
    void target.offsetWidth;
    target.classList.add('flash');
    setTimeout(() => target.classList.remove('flash'), 1600);
  }
  if (notch?.surfaces) notch.surfaces.on(event => { if (event.type === 'focus') focusTask((event.data || {}).key); });

  // MARK: Size

  let lastHeight = 0;
  function resize() {
    // The page reports its own height; the island caps it (480 normal, 660 in the big view).
    const height = Math.max(60, Math.min(big ? 660 : 480, Math.ceil($('app').getBoundingClientRect().height)));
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
