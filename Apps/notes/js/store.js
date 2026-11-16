// Tasks: the list and its timers. Saved in the app's data folder (notch.setAppState), with a local copy as a fallback.
// On the first run the open to-dos of the old Notes app (notes.json in the same data folder) come over with their time.
(function () {
  'use strict';
  const KEY = 'tasks.v1';
  const notch = window.notch;
  let data = { version: 1, tasks: [], imported: false };
  const listeners = new Set();

  const uid = () => Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
  const now = () => Date.now();

  function normalized(raw) {
    if (!raw || !Array.isArray(raw.tasks)) return null;
    const tasks = raw.tasks.filter(t => t && typeof t.id === 'string' && typeof t.title === 'string').map(t => ({
      id: t.id,
      title: t.title.slice(0, 1000),
      done: !!t.done,
      doneAt: Number.isFinite(t.doneAt) ? t.doneAt : null,
      spent: Number.isFinite(t.spent) && t.spent > 0 ? t.spent : 0,
      startedAt: Number.isFinite(t.startedAt) ? t.startedAt : null,
      // A time limit in minutes (the warning and the alert come from it); null: none.
      limit: Number.isFinite(t.limit) && t.limit > 0 ? Math.min(t.limit, 1440) : null,
      created: Number.isFinite(t.created) ? t.created : now()
    }));
    return { version: 1, tasks, imported: !!raw.imported };
  }

  /// Open to-dos of the old Notes app, with the time tracked on them.
  function fromNotes(text) {
    try {
      const notes = JSON.parse(text);
      const tasks = [];
      for (const page of notes.pages || []) {
        for (const block of page.blocks || []) {
          const title = String(block.text || '').trim();
          if (block.type !== 'todo' || block.checked || !title) continue;
          tasks.push({ id: 'n-' + block.id, title: title.slice(0, 1000), done: false, doneAt: null,
            spent: Number.isFinite(block.spent) ? block.spent : 0, startedAt: null, created: page.updated || now() });
        }
      }
      return tasks;
    } catch (e) {
      console.error('Notes import failed', e);
      return [];
    }
  }

  async function load() {
    let loaded = null;
    try {
      const result = await notch?.getAppState();
      loaded = normalized(JSON.parse(result?.values?.[KEY] || 'null'));
    } catch (e) { console.error(e); }
    if (!loaded) {
      try { loaded = normalized(JSON.parse(localStorage.getItem(KEY) || 'null')); } catch (e) { console.error(e); }
    }
    data = loaded || data;
    if (!data.imported) {
      const text = await Promise.resolve(notch?.readDataFile('notes.json')).catch(() => null);
      if (text) {
        const known = new Set(data.tasks.map(t => t.id));
        data.tasks.push(...fromNotes(text).filter(t => !known.has(t.id)));
      }
      data.imported = true;
      save();
    }
    emit();
  }

  let saveTimer = null;
  function save() {
    const json = JSON.stringify(data);
    try { localStorage.setItem(KEY, json); } catch (e) { console.error(e); }
    clearTimeout(saveTimer);
    pending = json;
    saveTimer = setTimeout(flush, 300);
  }

  /// Sends the last change to the app now. The page calls it when it is hidden or closing: a change made less than 300 ms
  /// before would otherwise never reach the app's copy, which is the one read first on the next start.
  let pending = null;
  function flush() {
    clearTimeout(saveTimer);
    if (pending == null) return;
    const json = pending;
    pending = null;
    Promise.resolve(notch?.setAppState({ values: { [KEY]: json } })).catch(console.error);
  }

  function emit() { for (const listener of listeners) { try { listener(); } catch (e) { console.error(e); } } }
  function change() { save(); emit(); }

  const find = id => data.tasks.find(t => t.id === id);
  const elapsed = (t, at = now()) => t.spent + (t.startedAt ? Math.max(0, at - t.startedAt) : 0);
  const running = () => data.tasks.find(t => t.startedAt && !t.done) || null;

  function stopTimer(t) {
    if (!t || !t.startedAt) return;
    t.spent = elapsed(t);
    t.startedAt = null;
  }

  const Tasks = {
    load,
    flush,
    on(listener) { listeners.add(listener); return () => listeners.delete(listener); },
    all: () => data.tasks,
    open: () => data.tasks.filter(t => !t.done),
    done: () => data.tasks.filter(t => t.done),
    running,
    elapsed,
    add(title) {
      title = String(title || '').trim().slice(0, 1000);
      if (!title) return null;
      const task = { id: uid(), title, done: false, doneAt: null, spent: 0, startedAt: null, created: now() };
      data.tasks.push(task);
      change();
      return task;
    },
    rename(id, title) {
      const t = find(id);
      title = String(title || '').trim().slice(0, 1000);
      if (!t || !title || t.title === title) return;
      t.title = title;
      change();
    },
    remove(id) {
      data.tasks = data.tasks.filter(t => t.id !== id);
      change();
    },
    /// Starts the task's timer; any other running timer pauses first.
    start(id) {
      const t = find(id);
      if (!t || t.done || t.startedAt) return;
      stopTimer(running());
      t.startedAt = now();
      change();
    },
    pause(id) {
      const t = id ? find(id) : running();
      if (!t || !t.startedAt) return;
      stopTimer(t);
      change();
    },
    /// Minutes, or null / 0 to remove the limit.
    setLimit(id, minutes) {
      const t = find(id);
      if (!t) return;
      t.limit = minutes > 0 ? Math.min(Math.round(minutes), 1440) : null;
      change();
    },
    toggleDone(id) {
      const t = find(id);
      if (!t) return;
      stopTimer(t);
      t.done = !t.done;
      t.doneAt = t.done ? now() : null;
      change();
    },
    clearDone() {
      data.tasks = data.tasks.filter(t => !t.done);
      change();
    }
  };

  /// "1:05:09" for a running clock, "12m" / "1h 5m" for totals.
  Tasks.clock = function (ms) {
    const s = Math.floor(ms / 1000), h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, sec = s % 60;
    return (h ? h + ':' + String(m).padStart(2, '0') : m) + ':' + String(sec).padStart(2, '0');
  };
  Tasks.total = function (ms) {
    const m = Math.round(ms / 60000);
    if (m < 1) return ms > 0 ? '<1m' : '';
    return m >= 60 ? Math.floor(m / 60) + 'h' + (m % 60 ? ' ' + (m % 60) + 'm' : '') : m + 'm';
  };
  Tasks._fromNotes = fromNotes;
  Tasks._normalized = normalized;

  window.Tasks = Tasks;
})();
