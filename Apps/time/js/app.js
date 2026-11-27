// Time: the day tracker as an app. It logs the task timers that run (Tasks, Productive, ...) and "No task" when none does.
// The log itself is kept by NotchApps (DayTracker); this page shows it and starts or stops it.
(function () {
  'use strict';
  const notch = window.notch;
  const $ = id => document.getElementById(id);
  const safely = promise => Promise.resolve(promise).catch(console.error);

  const ARROW = {
    left: '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M10 3.5L5.5 8 10 12.5"/></svg>',
    right: '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M6 3.5L10.5 8 6 12.5"/></svg>'
  };
  $('prev').innerHTML = ARROW.left;
  $('next').innerHTML = ARROW.right;

  const MIN_ROW_MS = 5000;
  let snap = null;
  let snapAt = Date.now();
  let offset = 0;

  const pad = n => String(n).padStart(2, '0');
  /// "5:20" (hours:minutes) for totals, "1:05:09" for a running clock.
  const hm = seconds => { const m = Math.floor(Math.max(0, seconds) / 60); return Math.floor(m / 60) + ':' + pad(m % 60); };
  const clock = seconds => { const s = Math.floor(Math.max(0, seconds)); const h = Math.floor(s / 3600); return (h ? h + ':' + pad(Math.floor(s / 60) % 60) : Math.floor(s / 60)) + ':' + pad(s % 60); };
  /// A length for a log row: seconds under a minute ("42s"), else hours:minutes.
  const span = seconds => seconds < 60 ? Math.max(0, Math.floor(seconds)) + 's' : hm(seconds);
  const time = ms => new Date(ms).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
  const dayName = (ms, off) => {
    if (off === 0) return 'Today';
    if (off === -1) return 'Yesterday';
    return new Date(ms).toLocaleDateString([], { weekday: 'short', day: 'numeric', month: 'short' });
  };

  function load() {
    if (!notch?.tracker) return;
    safely(notch.tracker.get(offset).then(data => { snap = data; snapAt = Date.now(); render(); }));
  }

  // MARK: Page

  function render() {
    if (!snap) return;
    const now = Date.now();
    const on = !!snap.on;
    $('hero').classList.toggle('off', !on);
    $('toggle').textContent = on ? 'Stop' : 'Start';
    $('toggle').classList.toggle('running', on);

    // Today's total counts up while the open segment is in today's log.
    const day = snap.day;
    const live = offset === 0 && on && snap.current;
    const total = day.total + (live ? (now - snapAt) / 1000 : 0);
    $('heroCaption').textContent = offset === 0 ? (on ? 'Tracked today' : 'Tracked today · off') : 'Tracked ' + dayName(day.start, offset).toLowerCase();
    $('total').textContent = hm(total);

    const current = snap.current;
    $('dot').className = 'dot' + (on ? (current && !current.untitled ? ' live' : ' nothing') : '');
    $('nowTitle').textContent = !on ? 'Not tracking' : current ? (current.untitled ? 'No task' : current.title) : 'No task';
    $('nowTitle').classList.toggle('nothing', !on || !current || current.untitled);
    $('nowSub').textContent = !on ? 'Start to log your time' : current && !current.untitled && current.app ? current.app : 'No timer is running';
    $('nowTime').textContent = on && current ? clock((now - current.start) / 1000) : '';

    // Day bar and log.
    $('dayTitle').textContent = dayName(day.start, offset);
    $('next').disabled = offset >= 0;
    $('prev').disabled = !snap.hasEarlier;
    const tracked = day.total - day.untitled + (live && current && !current.untitled ? (now - snapAt) / 1000 : 0);
    const nothing = day.untitled + (live && current && current.untitled ? (now - snapAt) / 1000 : 0);
    const meets = snap.meetings || { total: 0, parts: [] };
    const inMeeting = meets.total ? meets.total + (offset === 0 ? (now - snapAt) / 1000 * meets.parts.filter(p => p.end == null).length : 0) : 0;
    $('totals').textContent = (day.parts.length ? hm(tracked) + ' on tasks · ' + hm(nothing) + ' no task' : '') + (meets.parts.length ? (day.parts.length ? ' · ' : '') + hm(inMeeting) + ' in meetings' : '');

    const list = $('log');
    // Tasks and calls in one list, newest first. A call runs beside a task, so it has its own look and no share of the total.
    const rows = day.parts.map(p => ({ ...p, meeting: false }))
      .concat(meets.parts.map(p => ({ ...p, meeting: true, app: p.site, untitled: false })))
      // A closed stretch of a few seconds (old data: a task paused and resumed) is noise, not a row.
      .filter(r => r.end == null || r.end - r.start >= MIN_ROW_MS)
      .sort((a, b) => b.start - a.start);
    const key = JSON.stringify([offset, rows.length, rows[0] && rows[0].start, rows.map(r => r.end == null), on]);
    if (list.dataset.key !== key) {
      list.dataset.key = key;
      list.innerHTML = '';
      for (const part of rows) {
        const li = document.createElement('li');
        const linked = !part.meeting && !part.untitled && !!part.source;
        li.className = 'seg' + (part.end == null ? ' live' : '') + (part.meeting ? ' meeting' : '') + (linked ? ' link' : '');
        if (linked) {
          li.title = 'Open the task';
          li.addEventListener('click', () => safely(notch.tracker.open(part.source)));
        }
        const range = document.createElement('span');
        range.className = 'range num';
        range.textContent = time(part.start) + ' – ' + (part.end == null ? 'now' : time(part.end));
        const what = document.createElement('span');
        what.className = 'what';
        const name = document.createElement('div');
        name.className = 'name' + (part.untitled ? ' nothing' : '');
        name.textContent = part.meeting ? (part.title || 'Meeting') : part.untitled ? 'No task' : part.title;
        what.append(name);
        if (part.meeting || (!part.untitled && part.app)) {
          const via = document.createElement('div');
          via.className = 'via';
          via.textContent = part.meeting ? 'Meeting · ' + part.site : part.app;
          what.append(via);
        }
        const len = document.createElement('span');
        len.className = 'len num';
        len.dataset.start = part.start;
        len.dataset.end = part.end == null ? '' : part.end;
        li.append(range, what, len);
        list.append(li);
      }
    }
    // Lengths of the open and the closed segments (the open one counts).
    for (const len of list.querySelectorAll('.len')) {
      const start = Number(len.dataset.start);
      const end = len.dataset.end === '' ? now : Number(len.dataset.end);
      len.textContent = span((end - start) / 1000);
    }
    const empty = $('empty');
    empty.hidden = rows.length > 0;
    empty.textContent = on ? 'Nothing logged yet.' : offset === 0 ? 'Start the tracker: it logs the task that runs, or No task.' : 'Nothing was tracked this day.';
  }

  $('toggle').addEventListener('click', () => {
    if (!snap) return;
    safely(notch.tracker.setOn(!snap.on, offset).then(data => { snap = data; snapAt = Date.now(); render(); }));
  });
  $('prev').addEventListener('click', () => { offset -= 1; load(); });
  $('next').addEventListener('click', () => { if (offset < 0) { offset += 1; load(); } });

  // Big view: the island is a large fixed window; the log then fills it.
  const setBig = big => { document.documentElement.classList.toggle('big', !!big); lastHeight = 0; setTimeout(resize, 0); };
  if (notch?.island) {
    safely(notch.island.view().then(v => setBig(v.big)));
    notch.island.on('view', v => setBig(v.big));
  }

  if (notch?.surfaces) notch.surfaces.on(event => { if (event.type === 'tracker') load(); });
  const tick = setInterval(render, 1000);
  load();

  // MARK: Size

  let lastHeight = 0;
  function resize() {
    const big = document.documentElement.classList.contains('big');
    const height = Math.max(60, Math.min(big ? 660 : 480, Math.ceil($('app').getBoundingClientRect().height)));
    if (height !== lastHeight && notch?.island) { lastHeight = height; safely(notch.island.resize(height)); }
  }
  new ResizeObserver(resize).observe($('app'));
  resize();
  window.addEventListener('pagehide', () => clearInterval(tick));
})();
